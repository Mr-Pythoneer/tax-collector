import Foundation

/// How a TCClient reaches Tax Collector's background process.
@MainActor
public protocol TCTransport: AnyObject {
    /// Called with every new state the process pushes, and when the connection comes or goes.
    var onState: (TCState) -> Void { get set }
    var onConnected: (Bool) -> Void { get set }
    func start()
    func send(_ command: TCCommand, token: String?) async -> TCResponse?
}

/// Inside the background process itself (the lock window and the checkpoint): straight to the handler.
@MainActor
public final class LocalTransport: TCTransport {
    public var onState: (TCState) -> Void = { _ in }
    public var onConnected: (Bool) -> Void = { _ in }
    private let handler: (TCCommand, String?) async -> TCResponse
    private let current: () -> TCState

    public init(handler: @escaping (TCCommand, String?) async -> TCResponse, current: @escaping () -> TCState) {
        self.handler = handler
        self.current = current
    }

    public func start() {
        onConnected(true)
        onState(current())
    }

    /// The process calls this when its state changes.
    public func push(_ state: TCState) { onState(state) }

    public func send(_ command: TCCommand, token: String?) async -> TCResponse? {
        await handler(command, token)
    }
}

// MARK: XPC

/// The mach service the LaunchAgent registers. A test copy uses its own label, and its service is "<label>.agent".
public enum TCService {
    public static let defaultLabel = "io.github.mrpythoneer.taxcollector"
    public static func machService(label: String = defaultLabel) -> String { label + ".agent" }
    /// Only Ledger, signed by its developer, may connect.
    public static let clientRequirement =
        #"anchor apple generic and identifier "io.github.mrpythoneer.ledger" and certificate leaf[subject.OU] = "6XH7R2Q29D""#
}

/// What the process offers over XPC. Commands and state cross as property lists of the Codable types.
@objc public protocol TCServiceXPC {
    /// The state now, then pushes to the caller's `TCClientXPC` whenever it changes.
    func hello(reply: @escaping (Data) -> Void)
    /// A `TCCommand`; the reply is a `TCResponse`.
    func send(_ command: Data, token: String?, reply: @escaping (Data) -> Void)
}

/// What a connected app offers back: the state pushes.
@objc public protocol TCClientXPC {
    func stateChanged(_ state: Data)
}

/// The background process's side: accepts Ledger, runs its commands, pushes state.
@MainActor
public final class TCXPCServer: NSObject, NSXPCListenerDelegate {
    private let listener: NSXPCListener
    private nonisolated let requirement: String?
    private let handler: (TCCommand, String?) async -> TCResponse
    private let current: () -> TCState
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var lastPushed: Data?

    /// `requirement` nil accepts any caller (only for tests on a throwaway service).
    public init(machService: String, requirement: String? = TCService.clientRequirement,
                handler: @escaping (TCCommand, String?) async -> TCResponse, current: @escaping () -> TCState) {
        listener = NSXPCListener(machServiceName: machService)
        self.requirement = requirement
        self.handler = handler
        self.current = current
        super.init()
        listener.delegate = self
    }

    public func start() { listener.resume() }

    /// XPC asks on its own queue, so this sets the connection up there and records it on the main actor.
    public nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if let requirement { connection.setCodeSigningRequirement(requirement) }
        connection.exportedInterface = NSXPCInterface(with: TCServiceXPC.self)
        connection.exportedObject = ServiceObject(server: self)
        connection.remoteObjectInterface = NSXPCInterface(with: TCClientXPC.self)
        let key = ObjectIdentifier(connection)
        let forget: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.connections[key] = nil }
        }
        connection.invalidationHandler = forget
        connection.interruptionHandler = forget
        let box = ConnectionBox(connection)
        Task { @MainActor in self.connections[key] = box.connection }
        connection.resume()
        return true
    }

    private final class ConnectionBox: @unchecked Sendable {
        let connection: NSXPCConnection
        init(_ c: NSXPCConnection) { connection = c }
    }

    /// Sends the state to every connected app if it changed since the last push.
    public func push(_ state: TCState) {
        guard !connections.isEmpty else { lastPushed = nil; return }
        let data = TCCodec.encode(state)
        guard data != lastPushed else { return }
        lastPushed = data
        for connection in connections.values {
            (connection.remoteObjectProxyWithErrorHandler { _ in } as? TCClientXPC)?.stateChanged(data)
        }
    }

    fileprivate func stateData() -> Data { TCCodec.encode(current()) }

    fileprivate func run(_ data: Data, token: String?) async -> Data {
        guard let command = TCCodec.decode(TCCommand.self, from: data) else {
            return TCCodec.encode(TCResponse(reply: .refused("Tax Collector didn't understand that. Is it up to date?"), state: nil))
        }
        let response = await handler(command, token)
        if let state = response.state { lastPushed = TCCodec.encode(state) }
        return TCCodec.encode(response)
    }

    private final class ServiceObject: NSObject, TCServiceXPC {
        weak var server: TCXPCServer?
        init(server: TCXPCServer) { self.server = server }

        func hello(reply: @escaping (Data) -> Void) {
            Task { @MainActor in reply(self.server?.stateData() ?? Data()) }
        }

        func send(_ command: Data, token: String?, reply: @escaping (Data) -> Void) {
            Task { @MainActor in
                guard let server = self.server else { return reply(Data()) }
                reply(await server.run(command, token: token))
            }
        }
    }
}

/// Ledger's side: connects to the process's mach service, reconnecting when it restarts.
@MainActor
public final class XPCTransport: NSObject, TCTransport, TCClientXPC {
    public var onState: (TCState) -> Void = { _ in }
    public var onConnected: (Bool) -> Void = { _ in }
    private let machService: String
    private var connection: NSXPCConnection?
    private var retry: Task<Void, Never>?

    public init(machService: String = TCService.machService()) {
        self.machService = machService
    }

    public func start() { connect() }

    private func connect() {
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
        let c = NSXPCConnection(machServiceName: machService, options: [])
        c.remoteObjectInterface = NSXPCInterface(with: TCServiceXPC.self)
        c.exportedInterface = NSXPCInterface(with: TCClientXPC.self)
        c.exportedObject = self
        // Interrupted: the process quit or was force-quit; launchd starts it again. Invalid: no such service.
        c.interruptionHandler = { [weak self] in Task { @MainActor in self?.lost() } }
        c.invalidationHandler = { [weak self] in Task { @MainActor in self?.lost(invalid: true) } }
        connection = c
        c.resume()
        hello()
    }

    private func hello() {
        guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            Task { @MainActor in self?.lost() }
        }) as? TCServiceXPC else { return lost() }
        proxy.hello { [weak self] data in
            Task { @MainActor in
                guard let self, let state = TCCodec.decode(TCState.self, from: data) else { return }
                self.retry?.cancel()
                self.retry = nil
                self.onConnected(true)
                self.onState(state)
            }
        }
    }

    private func lost(invalid: Bool = false) {
        onConnected(false)
        guard retry == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                self.retry = nil
                if invalid { self.connect() } else { self.hello() }
                return
            }
        }
    }

    public nonisolated func stateChanged(_ state: Data) {
        guard let decoded = TCCodec.decode(TCState.self, from: state) else { return }
        Task { @MainActor in self.onState(decoded) }
    }

    public func send(_ command: TCCommand, token: String?) async -> TCResponse? {
        guard let connection else { return nil }
        let data = TCCodec.encode(command)
        return await withCheckedContinuation { (done: CheckedContinuation<TCResponse?, Never>) in
            let once = Once(done)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.resume(nil) } as? TCServiceXPC
            guard let proxy else { return once.resume(nil) }
            proxy.send(data, token: token) { reply in once.resume(TCCodec.decode(TCResponse.self, from: reply)) }
        }
    }

    /// Resumes a continuation at most once (XPC can call both the reply and the error handler).
    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<TCResponse?, Never>?
        private let lock = NSLock()
        init(_ c: CheckedContinuation<TCResponse?, Never>) { continuation = c }
        func resume(_ value: TCResponse?) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}

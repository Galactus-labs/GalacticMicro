import Foundation

// GalacticMicro — a tiny user-mode microkernel.
//
// The kernel does only three things, like a real microkernel:
//   1. schedule tasks
//   2. pass messages between tasks (IPC)
//   3. keep the task table
// Everything else (console, filesystem, clock, shell) is a separate
// task that talks to the others by messages. No task can touch
// another task's memory; the message is the only door.

struct Message {
    let from: Int          // sender task id
    let to: Int            // receiver task id
    let kind: String       // e.g. "console.write", "fs.read"
    let payload: String
}

final class KernelTask {
    let id: Int
    let name: String
    // A task is just a step function: given one message, return
    // messages to send on. It never runs except when scheduled.
    let step: (Message, Kernel) -> [Message]

    init(id: Int, name: String, step: @escaping (Message, Kernel) -> [Message]) {
        self.id = id
        self.name = name
        self.step = step
    }
}

final class Kernel: ObservableObject {
    @Published var consoleLines: [String] = []
    @Published var importedRoms: [Rom] = [] // .grom files the user imported
    private(set) var tasks: [Int: KernelTask] = [:]
    private var nextId = 1
    private var queue: [Message] = []
    private(set) var messagesPassed = 0
    private var running = false

    @discardableResult
    func spawn(name: String, step: @escaping (Message, Kernel) -> [Message]) -> Int {
        let id = nextId
        nextId += 1
        tasks[id] = KernelTask(id: id, name: name, step: step)
        return id
    }

    func taskId(named name: String) -> Int? {
        tasks.values.first { $0.name == name }?.id
    }

    // The one syscall: send a message. Delivery is the scheduler's job.
    func send(_ message: Message) {
        guard tasks[message.to] != nil else { return }
        queue.append(message)
        run()
    }

    func send(kind: String, payload: String, from: Int, toName name: String) {
        guard let id = taskId(named: name) else { return }
        send(Message(from: from, to: id, kind: kind, payload: payload))
    }

    // Cooperative scheduler: deliver queued messages one at a time,
    // running the receiving task for exactly one step per message.
    private func run() {
        if running { return }
        running = true
        while !queue.isEmpty {
            let message = queue.removeFirst()
            guard let task = tasks[message.to] else { continue }
            messagesPassed += 1
            queue.append(contentsOf: task.step(message, self))
        }
        running = false
    }

    func printToConsole(_ line: String) {
        DispatchQueue.main.async { self.consoleLines.append(line) }
    }
}

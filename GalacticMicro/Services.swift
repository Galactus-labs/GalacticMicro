import Foundation

// System services. Each one is an ordinary task — the kernel does
// not know what a "file" or a "clock" is. That is the microkernel
// idea: services live outside the kernel and speak IPC.

enum Services {
    static func boot(_ kernel: Kernel) {
        // Console service: the only task allowed to draw text.
        kernel.spawn(name: "console") { msg, kernel in
            if msg.kind == "console.write" {
                kernel.printToConsole(msg.payload)
            }
            return []
        }

        // Clock service.
        kernel.spawn(name: "clock") { msg, _ in
            guard msg.kind == "clock.now" else { return [] }
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return [Message(from: msg.to, to: msg.from,
                            kind: "clock.reply", payload: f.string(from: Date()))]
        }

        // Filesystem service: an in-memory file table, owned by
        // this task alone. Other tasks ask by message.
        var files: [String: String] = [
            "readme.txt": "Welcome to GalacticMicro.\nEvery service here is a separate task.\nTry: ps, ls, cat readme.txt, date, echo hi",
            "about.txt": "GalacticMicro v0.3 — a user-mode microkernel.\nKernel: scheduler + IPC + task table. Nothing else."
        ]
        kernel.spawn(name: "fs") { msg, _ in
            switch msg.kind {
            case "fs.list":
                let names = files.keys.sorted().joined(separator: "  ")
                return [Message(from: msg.to, to: msg.from, kind: "fs.reply", payload: names)]
            case "fs.read":
                let body = files[msg.payload] ?? "cat: \(msg.payload): no such file"
                return [Message(from: msg.to, to: msg.from, kind: "fs.reply", payload: body)]
            case "fs.write":
                // payload: "name\ncontent"
                let parts = msg.payload.split(separator: "\n", maxSplits: 1)
                if parts.count == 2 {
                    files[String(parts[0])] = String(parts[1])
                    return [Message(from: msg.to, to: msg.from, kind: "fs.reply",
                                    payload: "wrote \(parts[0])")]
                }
                return []
            default:
                return []
            }
        }

        // Shell task: parses commands, but does no work itself —
        // it sends messages to services and prints their replies
        // through the console service.
        kernel.spawn(name: "shell") { msg, kernel in
            let shellId = msg.to
            func out(_ text: String) -> Message {
                Message(from: shellId, to: kernel.taskId(named: "console") ?? shellId,
                        kind: "console.write", payload: text)
            }
            switch msg.kind {
            case "shell.command":
                let line = msg.payload.trimmingCharacters(in: .whitespaces)
                let parts = line.split(separator: " ", maxSplits: 1)
                let cmd = parts.first.map(String.init) ?? ""
                let arg = parts.count > 1 ? String(parts[1]) : ""
                switch cmd {
                case "":
                    return []
                case "help":
                    return [out("commands: help  ps  ls  cat <file>  write <file> <text>  date  echo <text>  ipc  programs  run <guest>  roms  boot <rom>")]
                case "ps":
                    let rows = kernel.tasks.values.sorted { $0.id < $1.id }
                        .map { "  \($0.id)  \($0.name)" }.joined(separator: "\n")
                    return [out("PID  TASK\n" + rows)]
                case "ipc":
                    return [out("messages passed so far: \(kernel.messagesPassed)")]
                case "echo":
                    return [out(arg)]
                case "ls":
                    return [Message(from: shellId, to: kernel.taskId(named: "fs") ?? shellId,
                                    kind: "fs.list", payload: "")]
                case "cat":
                    return [Message(from: shellId, to: kernel.taskId(named: "fs") ?? shellId,
                                    kind: "fs.read", payload: arg)]
                case "write":
                    let p = arg.split(separator: " ", maxSplits: 1)
                    guard p.count == 2 else { return [out("usage: write <file> <text>")] }
                    return [Message(from: shellId, to: kernel.taskId(named: "fs") ?? shellId,
                                    kind: "fs.write", payload: "\(p[0])\n\(p[1])")]
                case "date":
                    return [Message(from: shellId, to: kernel.taskId(named: "clock") ?? shellId,
                                    kind: "clock.now", payload: "")]
                case "programs":
                    let names = GuestPrograms.bundled.map { $0.name }.joined(separator: "  ")
                    return [out("guest programs: \(names)")]
                case "run":
                    guard let program = GuestPrograms.bundled.first(where: { $0.name == arg }) else {
                        return [out("run: no guest program '\(arg)' (try programs)")]
                    }
                    // Spawn the guest as its own task; it runs only
                    // when the scheduler delivers its start message.
                    let guestId = kernel.spawn(name: "guest:\(program.name)") { msg, kernel in
                        if msg.kind == "guest.start" {
                            GuestVM(program: program, pid: msg.to).run(kernel: kernel)
                        }
                        return []
                    }
                    return [Message(from: shellId, to: guestId, kind: "guest.start", payload: "")]
                case "roms":
                    let names = (kernel.importedRoms + BundledRoms.all).map { "\($0.name) \($0.version)" }.joined(separator: "  ")
                    return [out("ROMs: \(names)")]
                case "boot":
                    guard let rom = (kernel.importedRoms + BundledRoms.all).first(where: { $0.name.lowercased() == arg.lowercased() }) else {
                        return [out("boot: no ROM '\(arg)' (try roms)")]
                    }
                    return rom.boot(kernel: kernel, from: shellId)
                default:
                    return [out("\(cmd): unknown command (try help)")]
                }
            case "fs.reply", "clock.reply":
                return [out(msg.payload)]
            default:
                return []
            }
        }

        // Boot banner, sent the microkernel way: a message.
        if let console = kernel.taskId(named: "console") {
            kernel.send(Message(from: 0, to: console, kind: "console.write",
                                payload: "GalacticMicro v0.3 — user-mode microkernel\n4 tasks booted: console, clock, fs, shell. ROMs: boot Galactic\nType 'help' and tap Send."))
        }
    }
}

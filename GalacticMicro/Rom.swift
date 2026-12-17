import Foundation

// GalacticMicro ROMs — our own bootable guest packs.
//
// A .grom is one text file:
//   name: Galactic
//   identifier: uk.bonjo-client.galactic
//   version: 1.0
//   init: hello
//   ---
//   [guest:hello]
//   PRINTS "hi"
//   HALT
//   [file:motd.txt]
//   Welcome to the Galactic ROM.
//
// Booting a ROM: kernel reads the manifest, installs its files
// into the fs task (by IPC), spawns each guest as a task, then
// starts the init guest. Like a Nyxian ROM, but our format,
// our signing rules (none yet), our kernel.

struct Rom {
    let name: String
    let identifier: String
    let version: String
    let initGuest: String
    let guests: [GuestProgram]
    let files: [(name: String, content: String)]

    static func parse(_ text: String) -> Rom? {
        var name = "", identifier = "", version = "", initGuest = ""
        var guests: [GuestProgram] = []
        var files: [(String, String)] = []
        var section: (kind: String, title: String, body: [String])? = nil
        var inManifest = true

        func flush() {
            guard let s = section else { return }
            let body = s.body.joined(separator: "\n")
            if s.kind == "guest" {
                guests.append(GuestProgram(name: s.title, source: body))
            } else if s.kind == "file" {
                files.append((s.title, body))
            }
            section = nil
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if inManifest {
                if line.trimmingCharacters(in: .whitespaces) == "---" {
                    inManifest = false
                    continue
                }
                let kv = line.split(separator: ":", maxSplits: 1)
                if kv.count == 2 {
                    let key = kv[0].trimmingCharacters(in: .whitespaces)
                    let value = kv[1].trimmingCharacters(in: .whitespaces)
                    switch key {
                    case "name": name = value
                    case "identifier": identifier = value
                    case "version": version = value
                    case "init": initGuest = value
                    default: break
                    }
                }
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[guest:") && trimmed.hasSuffix("]") {
                flush()
                section = ("guest", String(trimmed.dropFirst(7).dropLast()), [])
            } else if trimmed.hasPrefix("[file:") && trimmed.hasSuffix("]") {
                flush()
                section = ("file", String(trimmed.dropFirst(6).dropLast()), [])
            } else if section != nil {
                section?.body.append(line)
            }
        }
        flush()
        guard !name.isEmpty, !guests.isEmpty else { return nil }
        return Rom(name: name, identifier: identifier, version: version,
                   initGuest: initGuest.isEmpty ? guests[0].name : initGuest,
                   guests: guests, files: files)
    }

    func boot(kernel: Kernel, from shellId: Int) -> [Message] {
        var out: [Message] = []
        func console(_ text: String) -> Message {
            Message(from: shellId, to: kernel.taskId(named: "console") ?? shellId,
                    kind: "console.write", payload: text)
        }
        out.append(console("[boot] ROM \(name) \(version) (\(identifier))"))
        out.append(console("[boot] \(guests.count) guests, \(files.count) files, init=\(initGuest)"))
        // Install ROM files into the fs task by IPC.
        if let fs = kernel.taskId(named: "fs") {
            for file in files {
                out.append(Message(from: shellId, to: fs, kind: "fs.write",
                                   payload: "\(file.name)\n\(file.content)"))
            }
        }
        // Spawn every guest as a task; start init last.
        var initId: Int? = nil
        for guest in guests {
            let id = kernel.spawn(name: "guest:\(guest.name)") { msg, kernel in
                if msg.kind == "guest.start" {
                    GuestVM(program: guest, pid: msg.to).run(kernel: kernel)
                }
                return []
            }
            if guest.name == initGuest { initId = id }
        }
        if let initId = initId {
            out.append(Message(from: shellId, to: initId, kind: "guest.start", payload: ""))
        }
        return out
    }
}

enum BundledRoms {
    static let all: [Rom] = [
        Rom.parse("""
        name: Galactic
        identifier: uk.bonjo-client.galactic
        version: 1.0
        init: hello
        ---
        [guest:hello]
        PRINTS "Galactic ROM booted!"
        SYSCALL 2
        PRINT R0
        PRINTS "Try: run counter, cat motd.txt"
        HALT
        [guest:counter]
        LOADI R1, 1
        LOADI R2, 6
        loop:
        PRINT R1
        ADDI R1, 1
        MOV R3, R2
        SUB R3, R1
        JNZ R3, loop
        HALT
        [file:motd.txt]
        Welcome to the Galactic ROM.
        This file was installed by the ROM at boot.
        """)!,
        Rom.parse("""
        name: MathPack
        identifier: uk.bonjo-client.mathpack
        version: 1.0
        init: fib
        ---
        [guest:fib]
        LOADI R1, 0
        LOADI R2, 1
        LOADI R4, 10
        loop:
        PRINT R1
        MOV R3, R1
        ADD R3, R2
        MOV R1, R2
        MOV R2, R3
        ADDI R4, -1
        JNZ R4, loop
        HALT
        [file:math.txt]
        MathPack ROM: fibonacci guest inside.
        """)!
    ]
}

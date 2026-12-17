import Foundation

// Guest programs, ksurface-style in miniature.
//
// A guest program is a separate file (.gmp), loaded into its own
// memory (registers + RAM the kernel and other guests cannot see).
// The guest cannot touch the console or filesystem directly: the
// only door is the SYSCALL instruction, which traps into the kernel.
// The kernel then asks the right service task by IPC message and
// hands the result back. That trap-and-answer loop is exactly how
// ksurface hosts guest iOS apps, just with our tiny instruction
// set instead of arm64 Mach-O binaries (the boss level, later).
//
// Instruction set (one per line, ; = comment, label: marks a jump):
//   LOADI Rn, imm      Rn = imm
//   MOV   Rn, Rm       Rn = Rm
//   ADD   Rn, Rm       Rn += Rm        (also ADDI Rn, imm)
//   SUB   Rn, Rm       Rn -= Rm
//   JMP   label
//   JZ    Rn, label    jump if Rn == 0
//   JNZ   Rn, label    jump if Rn != 0
//   PRINT Rn           print register as number   (syscall write)
//   PRINTS "text"      print text                 (syscall write)
//   SYSCALL n          trap: 1=write R0, 2=getpid, 3=exit(R0)
//   HALT               exit(0)

struct GuestProgram {
    let name: String
    let source: String
}

final class GuestVM {
    let name: String
    let pid: Int
    private var regs = [Int](repeating: 0, count: 8)
    private var ram = [Int](repeating: 0, count: 256) // guest-only memory
    private var pc = 0
    private(set) var exited = false
    private(set) var exitCode = 0
    private let lines: [String]
    private let labels: [String: Int]
    private var steps = 0
    private let stepLimit = 100_000 // runaway guest gets killed

    init(program: GuestProgram, pid: Int) {
        self.name = program.name
        self.pid = pid
        var cleaned: [String] = []
        var labels: [String: Int] = [:]
        for raw in program.source.split(separator: "\n") {
            var line = String(raw)
            if let semi = line.firstIndex(of: ";") { line = String(line[..<semi]) }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasSuffix(":") {
                labels[String(line.dropLast())] = cleaned.count
                continue
            }
            cleaned.append(line)
        }
        self.lines = cleaned
        self.labels = labels
    }

    private func reg(_ token: String) -> Int {
        let t = token.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("R"), let n = Int(t.dropFirst()), (0..<8).contains(n) { return n }
        return 0
    }

    // Run until exit or step limit. Output goes through the kernel:
    // every print is a write syscall, logged so you can see the trap.
    func run(kernel: Kernel) {
        func write(_ text: String) {
            kernel.send(kind: "console.write", payload: text, from: pid, toName: "console")
        }
        write("[kernel] guest '\(name)' started, pid \(pid), own memory 256 cells")
        while !exited && pc >= 0 && pc < lines.count {
            steps += 1
            if steps > stepLimit {
                write("[kernel] guest '\(name)' killed: step limit (infinite loop?)")
                exited = true
                exitCode = 137
                break
            }
            let line = lines[pc]
            pc += 1
            let parts = line.split(separator: " ", maxSplits: 1)
            let op = parts.first.map(String.init)?.uppercased() ?? ""
            let rest = parts.count > 1 ? String(parts[1]) : ""
            let args = rest.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }

            switch op {
            case "LOADI":
                if args.count == 2 { regs[reg(args[0])] = Int(args[1]) ?? 0 }
            case "MOV":
                if args.count == 2 { regs[reg(args[0])] = regs[reg(args[1])] }
            case "ADD":
                if args.count == 2 { regs[reg(args[0])] += regs[reg(args[1])] }
            case "ADDI":
                if args.count == 2 { regs[reg(args[0])] += Int(args[1]) ?? 0 }
            case "SUB":
                if args.count == 2 { regs[reg(args[0])] -= regs[reg(args[1])] }
            case "STORE": // STORE Rn, addr
                if args.count == 2, let a = Int(args[1]), (0..<256).contains(a) {
                    ram[a] = regs[reg(args[0])]
                }
            case "LOAD": // LOAD Rn, addr
                if args.count == 2, let a = Int(args[1]), (0..<256).contains(a) {
                    regs[reg(args[0])] = ram[a]
                }
            case "JMP":
                if let target = labels[rest] { pc = target }
            case "JZ":
                if args.count == 2, regs[reg(args[0])] == 0, let t = labels[args[1]] { pc = t }
            case "JNZ":
                if args.count == 2, regs[reg(args[0])] != 0, let t = labels[args[1]] { pc = t }
            case "PRINT":
                write("[syscall write] \(regs[reg(rest)])")
            case "PRINTS":
                let text = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                write("[syscall write] \(text)")
            case "SYSCALL":
                switch Int(rest) ?? 0 {
                case 1: write("[syscall write] \(regs[0])")
                case 2:
                    regs[0] = pid
                    write("[syscall getpid] -> \(pid)")
                case 3:
                    exitCode = regs[0]
                    exited = true
                default:
                    write("[kernel] guest '\(name)': unknown syscall \(rest)")
                }
            case "HALT":
                exited = true
                exitCode = 0
            default:
                write("[kernel] guest '\(name)': bad instruction '\(line)'")
                exited = true
                exitCode = 1
            }
        }
        write("[kernel] guest '\(name)' exited, code \(exitCode), \(steps) steps")
    }
}

enum GuestPrograms {
    static let bundled: [GuestProgram] = [
        GuestProgram(name: "hello", source: """
            ; hello.gmp — first guest program
            PRINTS "Hello from guest memory!"
            SYSCALL 2
            PRINT R0
            HALT
            """),
        GuestProgram(name: "counter", source: """
            ; counter.gmp — loop 1..5 using guest RAM
            LOADI R1, 1
            LOADI R2, 6
            loop:
            PRINT R1
            STORE R1, 0
            ADDI R1, 1
            MOV R3, R2
            SUB R3, R1
            JNZ R3, loop
            PRINTS "done"
            HALT
            """),
        GuestProgram(name: "fib", source: """
            ; fib.gmp — fibonacci, guest registers only
            LOADI R1, 0
            LOADI R2, 1
            LOADI R4, 8
            loop:
            PRINT R1
            MOV R3, R1
            ADD R3, R2
            MOV R1, R2
            MOV R2, R3
            ADDI R4, -1
            JNZ R4, loop
            HALT
            """)
    ]
}

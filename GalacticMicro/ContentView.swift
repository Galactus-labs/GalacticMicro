import SwiftUI
import UniformTypeIdentifiers

// GalacticMicro home screen — ksurface-style launcher, Galactic skin.
// ROMs and guests are apps on a grid; tapping one boots/runs it and
// opens its console window. The terminal is just one app among many.

struct HomeApp: Identifiable {
    let id = UUID()
    let name: String
    let symbol: String
    let command: String? // shell command to run on tap, nil = terminal
    let colors: [Color]
    var isImport: Bool = false // tap opens the .grom file picker
}

struct ContentView: View {
    @StateObject private var kernel = Kernel()
    @State private var booted = false
    @State private var openApp: HomeApp? = nil
    @State private var importingRom = false
    @State private var importError: String? = nil

    private var apps: [HomeApp] {
        kernel.importedRoms.map { rom in
            HomeApp(name: rom.name, symbol: "opticaldisc.fill",
                    command: "boot \(rom.name)", colors: [.pink, .purple])
        } + staticApps + [
            HomeApp(name: "Import ROM", symbol: "square.and.arrow.down.fill",
                    command: nil, colors: [.indigo, .blue], isImport: true)
        ]
    }

    private let staticApps: [HomeApp] = [
        HomeApp(name: "Galactic", symbol: "sparkles", command: "boot Galactic",
                colors: [.purple, .indigo]),
        HomeApp(name: "MathPack", symbol: "function", command: "boot MathPack",
                colors: [.blue, .cyan]),
        HomeApp(name: "Hello", symbol: "hand.wave.fill", command: "run hello",
                colors: [.orange, .pink]),
        HomeApp(name: "Counter", symbol: "number.circle.fill", command: "run counter",
                colors: [.green, .teal]),
        HomeApp(name: "Fibonacci", symbol: "chart.line.uptrend.xyaxis", command: "run fib",
                colors: [.mint, .green]),
        HomeApp(name: "Files", symbol: "folder.fill", command: "ls",
                colors: [.yellow, .orange]),
        HomeApp(name: "Tasks", symbol: "cpu.fill", command: "ps",
                colors: [.gray, .black]),
        HomeApp(name: "Terminal", symbol: "terminal.fill", command: nil,
                colors: [.black, .purple])
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.01, blue: 0.08),
                                    Color(red: 0.10, green: 0.04, blue: 0.25),
                                    .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                VStack(spacing: 4) {
                    Text("GalacticMicro")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [.white, .purple],
                                                        startPoint: .leading, endPoint: .trailing))
                    Text("user-mode microkernel · v0.3")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.top, 32)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 20)], spacing: 24) {
                    ForEach(apps) { app in
                        Button {
                            if app.isImport {
                                importingRom = true
                            } else {
                                openApp = app
                                if let command = app.command { send(command) }
                            }
                        } label: {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 18)
                                    .fill(LinearGradient(colors: app.colors,
                                                         startPoint: .topLeading,
                                                         endPoint: .bottomTrailing))
                                    .frame(width: 68, height: 68)
                                    .overlay(
                                        Image(systemName: app.symbol)
                                            .font(.system(size: 30))
                                            .foregroundColor(.white)
                                    )
                                    .shadow(color: app.colors.first?.opacity(0.6) ?? .clear,
                                            radius: 10, y: 4)
                                Text(app.name)
                                    .font(.caption)
                                    .foregroundColor(.white)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)

                Spacer()

                Text("tap a ROM to boot it · guests run in their own memory")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.bottom, 20)
            }
        }
        .fileImporter(isPresented: $importingRom,
                      allowedContentTypes: [UTType(filenameExtension: "grom") ?? .data,
                                            .plainText, .data]) { result in
            importRom(result)
        }
        .alert("Could not import ROM", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .sheet(item: $openApp) { app in
            ConsoleWindow(kernel: kernel, title: app.name, send: send)
        }
        .onAppear {
            if !booted {
                booted = true
                Services.boot(kernel)
            }
        }
    }

    private func importRom(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let rom = Rom.parse(text) else {
                importError = "That file is not a valid .grom. It needs a manifest (name:, init:), a --- line, and at least one [guest:name] section."
                return
            }
            kernel.importedRoms.removeAll {
                $0.identifier == rom.identifier && !rom.identifier.isEmpty
                    || $0.name.lowercased() == rom.name.lowercased()
            }
            kernel.importedRoms.append(rom)
            openApp = HomeApp(name: rom.name, symbol: "opticaldisc.fill",
                              command: "boot \(rom.name)", colors: [.pink, .purple])
            send("boot \(rom.name)")
        }
    }

    private func send(_ line: String) {
        guard let shell = kernel.taskId(named: "shell"),
              let console = kernel.taskId(named: "console") else { return }
        kernel.send(Message(from: 0, to: console, kind: "console.write", payload: "> \(line)"))
        kernel.send(Message(from: 0, to: shell, kind: "shell.command", payload: line))
    }
}

struct ConsoleWindow: View {
    @ObservedObject var kernel: Kernel
    let title: String
    let send: (String) -> Void
    @State private var input = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(kernel.consoleLines.enumerated()), id: \.offset) { i, line in
                                Text(line)
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundColor(.green)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(i)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: kernel.consoleLines.count) { _ in
                        if let last = kernel.consoleLines.indices.last {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
                HStack {
                    Text(">").font(.system(.body, design: .monospaced)).foregroundColor(.green)
                    TextField("command", text: $input)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(submit)
                    Button("Send", action: submit)
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Home") { dismiss() }
                }
            }
        }
    }

    private func submit() {
        send(input)
        input = ""
    }
}

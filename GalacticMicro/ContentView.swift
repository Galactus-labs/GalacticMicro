import SwiftUI

struct ContentView: View {
    @StateObject private var kernel = Kernel()
    @State private var input = ""
    @State private var booted = false

    var body: some View {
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
                    .onSubmit(send)
                Button("Send", action: send)
            }
            .padding()
        }
        .background(Color.black)
        .onAppear {
            if !booted {
                booted = true
                Services.boot(kernel)
            }
        }
    }

    private func send() {
        let line = input
        input = ""
        guard let shell = kernel.taskId(named: "shell"),
              let console = kernel.taskId(named: "console") else { return }
        kernel.send(Message(from: 0, to: console, kind: "console.write", payload: "> \(line)"))
        kernel.send(Message(from: 0, to: shell, kind: "shell.command", payload: line))
    }
}

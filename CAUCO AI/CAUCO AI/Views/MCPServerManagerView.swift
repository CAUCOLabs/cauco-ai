import SwiftUI

struct MCPServerManagerView: View {
    let manager: MCPServerManager
    @State private var name = "HTTP MCP server"
    @State private var endpoint = "http://127.0.0.1:38473/mcp"
    var body: some View {
        Form {
            Section("Configured servers") {
                ForEach(manager.configurations) { server in
                    VStack(alignment: .leading) {
                        HStack { Text(server.displayName).font(.headline); Spacer(); Text(manager.status[server.id] ?? "Disconnected").foregroundStyle(.secondary) }
                        if let endpoint = server.endpoint { Text(endpoint).font(.caption).foregroundStyle(.secondary) }
                        ForEach(manager.tools(for: server.id)) { tool in
                            Toggle(tool.name, isOn: Binding(get: { manager.selectedNames(for: server.id).contains(tool.name) }, set: { value in
                                var names = manager.selectedNames(for: server.id); if value { names.insert(tool.name) } else { names.remove(tool.name) }
                                Task { do { _ = try await manager.select(serverID: server.id, names: names) } catch { manager.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
                            }))
                        }
                        HStack {
                            Toggle("Enabled", isOn: Binding(get: { server.enabled }, set: { value in var next = server; next.enabled = value; manager.update(next) }))
                            Toggle("Auto-connect", isOn: Binding(get: { server.autoConnect }, set: { value in var next = server; next.autoConnect = value; manager.update(next) }))
                            Button("Connect") { Task { try? await manager.connect(id: server.id) } }
                            Button("Disconnect") { Task { await manager.disconnect(id: server.id) } }
                            Button("Remove", role: .destructive) { Task { await manager.remove(id: server.id) } }
                        }
                    }
                }
            }
            Section("Add Streamable HTTP server") {
                TextField("Display name", text: $name)
                TextField("Endpoint", text: $endpoint)
                Button("Add server") { manager.add(displayName: name, endpoint: endpoint) }
            }
            LabeledContent("Selected tools", value: "\(manager.selectedCount) / 5")
            LabeledContent("Schema tokens", value: "\(manager.schemaTokens)")
            if let error = manager.errorMessage { Text(error).foregroundStyle(.red) }
        }
    }
}

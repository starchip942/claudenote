import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("connected") private var connected = false
    @State private var copied = false
    @State private var confirming = false
    @AppStorage("teachingNotes") private var notes = ""
    @AppStorage("scratchOut") private var scratch = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(copied ? "Copied" : "Copy connector link") { copyLink(); copied = true }
                    Button("Make a new link", role: .destructive) { confirming = true }
                } header: { Text("Claude") } footer: {
                    Text("Claude sees your page through a connector, on your normal Claude plan. Your page is sent only while the button is orange, and the copy is deleted when you stop.")
                }
                Section {
                    TextField("For example: always draw a diagram for physics", text: $notes, axis: .vertical).lineLimit(3...8)
                } header: { Text("How you like things explained") } footer: {
                    Text("Claude already explains simply, one step at a time, with each calculation in its own box. Add anything else here.")
                }
                Section("Apple Pencil") {
                    LabeledContent("Squeeze", value: "Eraser, then back to your pen")
                    LabeledContent("Double-tap", value: "Undo")
                    LabeledContent("Hold still after drawing a shape", value: "Straightens it")
                    Toggle("Scratch over writing to erase it", isOn: $scratch)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Palette.accent)
        .confirmationDialog("Make a new link?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Make a new link", role: .destructive) { Keychain.key = Bridge.newKey(); UserDefaults.standard.set(0, forKey: "lastWriting"); connected = false; copied = false }
        } message: { Text("The old link stops working. You'll need to add the connector to Claude again.") }
    }
}

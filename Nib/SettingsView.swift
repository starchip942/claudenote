import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = Keychain.key
    @AppStorage("model") private var model = ClaudeModel.opus.rawValue
    @AppStorage("teachingNotes") private var notes = ""
    @AppStorage("scratchOut") private var scratch = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("API key", text: $key)
                        .textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                } header: { Text("Claude") } footer: {
                    Text("The key stays on this iPad. Each question is paid from your API balance, not your Claude plan. Your page is sent only when you ask something.")
                }
                Section("Model") {
                    ForEach(ClaudeModel.allCases) { m in
                        Button { model = m.rawValue } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.name).foregroundStyle(Palette.ink)
                                    Text(m.about).font(.subheadline).foregroundStyle(Palette.quiet)
                                }
                                Spacer()
                                if model == m.rawValue { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Palette.accent) }
                            }
                        }
                        .accessibilityAddTraits(model == m.rawValue ? .isSelected : [])
                    }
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
        .onDisappear {
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if k != Keychain.key { Keychain.key = k; NotificationCenter.default.post(name: .claudeKeyChanged, object: nil) }
        }
    }
}

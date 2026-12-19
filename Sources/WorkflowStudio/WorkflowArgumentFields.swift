import SwiftUI

struct WorkflowArgumentFields<Background: View>: View {
    @Binding var arguments: WorkflowArguments
    let focus: FocusState<LaunchIssue.Field?>.Binding
    let jsonNavigation: Int
    let fieldBackground: (LaunchIssue.Field) -> Background

    var body: some View {
        let form = arguments.fields != nil
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Text(AppLocalization.text(form ? "Paramètres du script" : "Arguments JSON")).fontWeight(.semibold)
                Spacer(minLength: 0)
                if form || arguments.decodedFields != nil {
                    Button { arguments.toggleMode() } label: {
                        Label(AppLocalization.text(form ? "Modifier le JSON" : "Afficher les champs"), systemImage: form ? "curlybraces" : "list.bullet.rectangle")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent)
                    .feedbackTarget("workflow.setup.args.toggle")
                    .disabled(arguments.issue != nil)
                    .help(arguments.issue?.message ?? AppLocalization.text("Conserver les valeurs et changer d’éditeur"))
                } else {
                    Text("Le script les reçoit dans args.").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
            if form {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(arguments.inputs) { input in
                        GridRow {
                            Text(input.title)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                                .lineLimit(2).truncationMode(.middle)
                                .frame(maxWidth: 155, alignment: .leading)
                                .help("args.\(input.name)")
                            control(input)
                        }
                    }
                }
            } else {
                JavaScriptEditor(text: $arguments.json, navigation: jsonNavigation, compact: true, editorLabel: "Arguments JSON")
                    .frame(height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(1)
                    .background(fieldBackground(.args))
                    .feedbackTarget("workflow.setup.args")
            }
        }
    }

    private func control(_ input: WorkflowInput) -> some View {
        let key = LaunchIssue.Field.input(input.name)
        let text = Binding(get: { arguments.value(for: input) }, set: { arguments.set($0, for: input) })
        let changed = arguments.fields?[input.name] != nil
        return HStack(spacing: 6) {
            switch input.defaultValue {
            case .boolean:
                Toggle(input.title, isOn: Binding(
                    get: { text.wrappedValue == "true" },
                    set: { text.wrappedValue = String($0) }
                ))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .feedbackTarget("workflow.setup.input." + input.name)
                Spacer(minLength: 0)
            case .number:
                TextField("Nombre", text: text)
                    .textFieldStyle(.plain).monospacedDigit()
                    .focused(focus, equals: key)
                    .accessibilityLabel(input.title)
                    .feedbackTarget("workflow.setup.input." + input.name)
            default:
                TextField("Valeur vide", text: text, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4)
                    .focused(focus, equals: key)
                    .accessibilityLabel(input.title)
                    .feedbackTarget("workflow.setup.input." + input.name)
            }
            if changed {
                Button {
                    arguments.set(nil, for: input)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: 23, height: 23).contentShape(Rectangle())
                }
                .buttonStyle(StudioPlainButton())
                .accessibilityLabel(AppLocalization.text("arguments.restoreDefault", params: ["name": input.title]))
                .feedbackTarget("workflow.setup.input.reset." + input.name)
                .help(AppLocalization.text("arguments.restoreScriptValue", params: ["value": input.defaultValue.formatted]))
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .background(fieldBackground(key))
    }
}

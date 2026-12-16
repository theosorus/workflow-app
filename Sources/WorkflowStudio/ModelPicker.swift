import SwiftUI

struct ModelList: View {
    let studio: Studio
    let harness: Harness
    let providerID: UUID?
    let selected: [String]
    let multiple: Bool
    var workflowDefault: String? = nil
    var searchRequest = 0
    let choose: (CatalogModel) -> Void

    @State private var query = ""
    @State private var selectedOnly = false
    @FocusState private var searching: Bool

    private var key: ModelCatalog.Key {
        ModelCatalog.Key(harness: harness, providerID: providerID, revision: studio.profiles.revision, runtime: studio.library.settings)
    }

    var body: some View {
        let state = studio.modelCatalog.state(for: key)
        let models = choices(state)
        let search = query.trimmed
        let canFilter = multiple && !selected.isEmpty && (models.count > 3 || selectedOnly)
        let checked = Set(selected)
        let filtered = models.filter { model in
            if canFilter && selectedOnly && !checked.contains(model.id) { return false }
            return search.isEmpty || model.title.localizedCaseInsensitiveContains(search) || model.id.localizedCaseInsensitiveContains(search)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                TextField("Rechercher un modèle", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .accessibilityLabel("Rechercher un modèle")
                    .feedbackTarget(target("search"))
                if !query.isEmpty {
                    StudioIconButton(icon: "xmark.circle.fill", label: "Effacer la recherche") { query = "" }
                        .feedbackTarget(target("clear"))
                }
                if canFilter {
                    Button { selectedOnly.toggle() } label: {
                        Label("Autorisés · \(selected.count)", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 28)
                    }
                    .buttonStyle(StudioPlainButton(selected: selectedOnly))
                    .accessibilityAddTraits(selectedOnly ? .isSelected : [])
                    .help(selectedOnly ? "Afficher tous les modèles" : "Afficher uniquement les modèles autorisés")
                    .feedbackTarget(target("selected"))
                }
                if case .loading? = state {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                        .accessibilityLabel("Chargement du catalogue")
                } else {
                    StudioIconButton(icon: "arrow.clockwise", label: "Actualiser le catalogue") { refresh(reload: true) }
                        .feedbackTarget(target("refresh"))
                }
            }
            .font(.system(size: 13))
            .padding(.leading, 10)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if searching {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.accent).allowsHitTesting(false)
                }
            }

            if let providerID, !studio.profiles[harness].providers.contains(where: { $0.id == providerID }) {
                Text("Choisis une connexion disponible pour accéder à ses modèles.")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
            } else if case let .failed(error)? = state {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.amber)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Catalogue indisponible").font(.system(size: 12, weight: .semibold))
                        Text(error).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            .lineLimit(2).help(error).textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    Button("Réessayer") { refresh(reload: true) }
                        .buttonStyle(StudioButton())
                        .feedbackTarget(target("retry"))
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if !filtered.isEmpty {
                let listHeight = filtered.reduce(CGFloat.zero) { $0 + ($1.title == $1.id ? 36 : 49) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filtered) { model in row(model) }
                    }
                    .padding(.trailing, 4)
                }
                .id(search)
                // The sheet reserves the remaining height. The Builder popover sizes itself to its short list.
                .frame(height: multiple ? nil : min(listHeight, 240))
            } else if case .loaded? = state {
                HStack(spacing: 8) {
                    Text(search.isEmpty ? "Aucun modèle disponible pour cette connexion." : "Aucun modèle trouvé.")
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    if !search.isEmpty {
                        Button("Tout afficher") { resetFilters() }
                            .buttonStyle(StudioButton())
                            .feedbackTarget(target("all"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            if multiple && filtered.isEmpty { Spacer(minLength: 0) }
        }
        .task(id: key) { refresh() }
        .onChange(of: key) { resetFilters() }
        .onChange(of: selected.isEmpty) { if selected.isEmpty { selectedOnly = false } }
        .onChange(of: searchRequest) {
            resetFilters()
            searching = true
        }
    }

    private func resetFilters() {
        query = ""
        selectedOnly = false
    }

    private func row(_ model: CatalogModel) -> some View {
        let checked = selected.contains(model.id)
        let symbol = multiple ? (checked ? "checkmark.square.fill" : "square") : (checked ? "checkmark.circle.fill" : "circle")
        return Button { choose(model) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? Palette.accent : Palette.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title).font(.system(size: 13, weight: checked ? .semibold : .medium))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.ink)
                    if model.title != model.id {
                        Text(model.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if model.id == workflowDefault {
                    Text("Par défaut")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                        .fixedSize()
                        .accessibilityLabel("Modèle par défaut pour ce workflow")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        }
        .buttonStyle(StudioPlainButton(selected: checked))
        .feedbackTarget("\(multiple ? "workflow.model" : "builder.model.option").\(model.id)")
        .help(model.id)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func target(_ action: String) -> String {
        "\(multiple ? "workflow" : "builder").catalog.\(action)"
    }

    private func choices(_ state: ModelCatalog.State?) -> [CatalogModel] {
        let listed: [CatalogModel]
        if case let .loaded(models)? = state { listed = models }
        else { listed = [] }
        let available = Set(listed.map(\.id))
        // Checking a row should not move its neighbors while selecting several models.
        return selected.filter { !available.contains($0) }.map { CatalogModel(id: $0) } + listed
    }

    private func refresh(reload: Bool = false) {
        studio.modelCatalog.load(key, runtime: studio.runtime, profiles: studio.profiles, reload: reload)
    }
}

struct ConnectionPicker: View {
    let profiles: HarnessProfiles
    let harness: Harness
    @Binding var providerID: UUID?

    var body: some View {
        let providers = profiles[harness].providers
        Picker("Connexion", selection: $providerID) {
            Text("Session locale de \(harness.title)").tag(UUID?.none)
            ForEach(providers) { provider in
                Text(provider.name.isEmpty ? provider.identifier : provider.name).tag(Optional(provider.id))
            }
            if let providerID, !providers.contains(where: { $0.id == providerID }) {
                Text("Connexion retirée").tag(Optional(providerID))
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .help(providers.first(where: { $0.id == providerID })?.name ?? "Connexion de \(harness.title)")
        .feedbackTarget("connection.\(harness.rawValue)")
    }
}

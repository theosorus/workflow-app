import SwiftUI

struct ModelList: View {
    let studio: Studio
    let harness: Harness
    let providerID: UUID?
    let selected: [String]
    let multiple: Bool
    let choose: (CatalogModel) -> Void

    @State private var query = ""

    private var key: ModelCatalog.Key {
        ModelCatalog.Key(harness: harness, providerID: providerID, revision: studio.profiles.revision, runtime: studio.library.settings)
    }

    var body: some View {
        let state = studio.modelCatalog.state(for: key)
        let models = choices(state)
        let filtered = models.filter { model in
            query.isEmpty || model.title.localizedCaseInsensitiveContains(query) || model.id.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Rechercher un modèle", text: $query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Rechercher un modèle")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Effacer la recherche")
                }
                Button { refresh(reload: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(state == .loading)
                    .help("Actualiser le catalogue")
                    .accessibilityLabel("Actualiser le catalogue")
            }
            .font(.system(size: 12))
            .padding(8)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            if case .loading? = state {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Découverte des modèles…").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
            if case let .failed(error)? = state {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Catalogue indisponible", systemImage: "exclamationmark.circle")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.amber)
                    Text(error).font(.system(size: 11)).foregroundStyle(Palette.muted)
                        .lineLimit(3).help(error).textSelection(.enabled)
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            }
            if case .loaded? = state, filtered.isEmpty {
                Text(query.isEmpty ? "Aucun modèle disponible pour cette connexion." : "Aucun modèle ne correspond à la recherche.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.vertical, 6)
            }
            if !filtered.isEmpty {
                let listHeight = filtered.reduce(CGFloat.zero) { $0 + ($1.title == $1.id ? 36 : 52) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filtered) { model in
                            row(model)
                        }
                    }
                    .padding(.trailing, 5)
                }
                .frame(height: min(listHeight, 252))
            }
        }
        .task(id: key) { refresh() }
        .onChange(of: key) { query = "" }
    }

    private func row(_ model: CatalogModel) -> some View {
        let checked = selected.contains(model.id)
        let symbol = multiple ? (checked ? "checkmark.square.fill" : "square") : (checked ? "checkmark.circle.fill" : "circle")
        return Button { choose(model) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .foregroundStyle(checked ? Palette.mint : Palette.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title).font(.system(size: 12, weight: checked ? .semibold : .medium)).lineLimit(1)
                    if model.title != model.id {
                        Text(model.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 3)
                if model.isDefault == true {
                    Text("Défaut du harnais").font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(checked ? Palette.mint.opacity(0.09) : Palette.card, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .feedbackTarget("\(multiple ? "workflow.model" : "builder.model.option").\(model.id)")
        .help(model.id)
        .accessibilityAddTraits(checked ? .isSelected : [])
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
            Text("Connexion du harnais").tag(UUID?.none)
            ForEach(providers) { provider in
                Text(provider.name.isEmpty ? provider.identifier : provider.name).tag(Optional(provider.id))
            }
            if let providerID, !providers.contains(where: { $0.id == providerID }) {
                Text("Connexion retirée").tag(Optional(providerID))
            }
        }
    }
}

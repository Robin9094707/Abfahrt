import SwiftUI

/// Störungen, Baustellen und Hinweise aus der VRR-Verkehrsinfo.
struct MessagesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var title = "Meldungen"
    /// Feste Auswahl (z. B. für eine Haltestelle). `nil` zeigt relevante bzw. alle Meldungen.
    var fixedMessages: [ServiceMessage]?

    @State private var query = ""
    @State private var scope: Scope = .relevant

    enum Scope: String, CaseIterable {
        case relevant = "Für dich"
        case all = "Alle"
    }

    var body: some View {
        NavigationStack {
            List {
                if fixedMessages == nil {
                    Picker("Auswahl", selection: $scope) {
                        ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                let messages = filtered
                if messages.isEmpty {
                    ContentUnavailableView(
                        model.messagesLoading ? "Lade Meldungen …" : "Keine Meldungen",
                        systemImage: model.messagesLoading ? "arrow.triangle.2.circlepath" : "checkmark.seal",
                        description: Text(model.messagesLoading ? "Die VRR-Verkehrsinfo wird abgerufen." : "Für deine Auswahl liegen gerade keine Störungen vor.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(messages) { message in
                        MessageRow(message: message)
                            .listRowBackground(Surface.card)
                    }
                }

                if let updated = model.messagesUpdatedAt {
                    Text("Stand \(Formatting.clock(updated)) · Quelle: VRR Verkehrsinfo")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .searchable(text: $query, prompt: "Linie, Haltestelle oder Stichwort")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Schließen")
                }
            }
            .refreshable { await model.loadMessages(force: true) }
            .task { await model.loadMessages(force: false) }
        }
    }

    private var filtered: [ServiceMessage] {
        let base = fixedMessages ?? (scope == .relevant ? model.relevantMessages : model.serviceMessages)
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return Array(base.prefix(300)) }
        let canonical = Departure.canonical(text)
        return base.filter { message in
            message.lines.contains(canonical)
                || message.title.localizedCaseInsensitiveContains(text)
                || (message.detail ?? "").localizedCaseInsensitiveContains(text)
                || message.stopNames.contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }
}

struct MessageRow: View {
    let message: ServiceMessage
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: message.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.15), in: .circle)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(message.title)
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(message.kindTitle)
                            if let validity = validityText { Text("·"); Text(validity) }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .buttonStyle(.plain)

            if !message.lines.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(Set(message.lines)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.prefix(20), id: \.self) { line in
                            Text(line)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Surface.raised, in: .capsule)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            if expanded {
                if let detail = message.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !message.stopNames.isEmpty {
                    Label(message.stopNames.prefix(6).joined(separator: ", "), systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let link = message.url, let url = URL(string: link) {
                    Link(destination: url) {
                        Label("Mehr beim VRR", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var tint: Color {
        if message.isHighPriority || (message.kind ?? "").contains("Blocking") { return Palette.cancel }
        return message.isWarning ? Palette.delay : Palette.accent
    }

    private var validityText: String? {
        let format = Date.FormatStyle().day().month(.abbreviated)
        switch (message.validFrom, message.validTo) {
        case let (from?, to?):
            return "\(from.formatted(format)) – \(to.formatted(format))"
        case let (nil, to?):
            return "bis \(to.formatted(format))"
        case let (from?, nil):
            return "seit \(from.formatted(format))"
        default:
            return nil
        }
    }
}

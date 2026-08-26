import SwiftUI

struct FavoritesView: View {
    @Environment(AbfahrtModel.self) private var model

    var body: some View {
        NavigationStack {
            ZStack {
                AbfahrtBackground()
                ScrollView {
                    LazyVStack(spacing: 13) {
                        if !activeReminders.isEmpty { remindersSection }
                        if model.favorites.isEmpty {
                            EmptyGlassState(
                                title: "Noch keine Favoriten",
                                message: "Tippe bei einer Haltestelle auf den Stern. Deine Favoriten erscheinen hier und können das Abfahrts-Widget versorgen.",
                                symbol: "star"
                            )
                        } else {
                            SectionHeader(title: "Meine Haltestellen", subtitle: "Live aktualisiert")
                            ForEach(model.favorites) { stop in
                                NavigationLink(value: stop) {
                                    VStack(spacing: 7) {
                                        StopCard(
                                            stop: stop,
                                            departures: model.favoriteBoards[stop.id] ?? [],
                                            isFavorite: true
                                        )
                                        if model.pinnedStopID == stop.id {
                                            Label("Im Widget angeheftet", systemImage: "pin.fill")
                                                .font(.caption.bold())
                                                .foregroundStyle(.cyan)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { model.pinForWidget(stop) } label: {
                                        Label("Für Widget anheften", systemImage: "pin")
                                    }
                                    Button(role: .destructive) { model.toggleFavorite(stop) } label: {
                                        Label("Favorit entfernen", systemImage: "star.slash")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
                .refreshable { await model.refreshFavorites() }
            }
            .navigationTitle("Favoriten")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await model.refreshFavorites() } } label: {
                        if model.isLoadingFavorites { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .buttonStyle(.glass)
                }
            }
            .navigationDestination(for: TransitStop.self) { StopDetailView(stop: $0) }
            .task {
                while !Task.isCancelled {
                    await model.refreshFavorites()
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Aktive Alarme", subtitle: "Zuverlässig mit AlarmKit")
            ForEach(activeReminders) { reminder in
                GlassCard {
                    HStack(spacing: 12) {
                        Image(systemName: "alarm.waves.left.and.right.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                            .frame(width: 44, height: 44)
                            .background(.orange.opacity(0.14), in: .rect(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(reminder.line) · \(reminder.destination)").font(.headline).lineLimit(1)
                            Text("Alarm \(reminder.fireDate.abfahrtTime) · Abfahrt \(reminder.departureDate.abfahrtTime)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(reminder.stopName).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer()
                        Button(role: .destructive) { model.cancelReminder(reminder) } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
    }

    private var activeReminders: [DepartureReminder] {
        model.reminders.filter { $0.departureDate > Date().addingTimeInterval(-300) }
    }
}


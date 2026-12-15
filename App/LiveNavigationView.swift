import MapKit
import SwiftUI

/// Vollbild-Navigation wie in Karten-Apps: Anweisung oben, Karte, Zeitstrahl unten.
struct LiveNavigationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var expanded = false
    @State private var confirmEnd = false
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color.black.ignoresSafeArea()
            if let journey = model.navJourney {
                map(journey)
                    .ignoresSafeArea()
                VStack(spacing: 10) {
                    topBar
                    InstructionCard()
                    ProblemsBanner()
                    Spacer(minLength: 0)
                    recenterButton
                    bottomPanel(journey)
                }
                .padding(.horizontal, 12)
            } else {
                StateCard(symbol: "flag.checkered", title: "Keine Navigation", message: "Plane im Tab „Route“ eine Verbindung und starte die Navigation.")
                    .padding()
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showAlternatives) {
            AlternativesSheet().environment(model)
        }
        .confirmationDialog("Navigation beenden?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Beenden", role: .destructive) {
                Task {
                    await model.endNavigation()
                    dismiss()
                }
            }
        }
        .task {
            await model.refreshNavigation(force: true)
        }
        .onChange(of: model.navigation == nil) { _, ended in
            if ended { dismiss() }
        }
    }

    // MARK: Karte

    private func map(_ journey: Journey) -> some View {
        Map(position: $camera) {
            JourneyMapContent(journey: journey, currentLeg: model.navState?.legIndex, guide: model.walkGuide)
            UserAnnotation()
            if let state = model.navState, state.phase == .riding, !state.isGPS, let position = state.position,
               let leg = journey.legs[safe: state.legIndex] {
                Annotation(leg.badgeLine, coordinate: position.clCoordinate) {
                    Image(systemName: leg.mode.symbol)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(Circle().fill(leg.mode.tint))
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .shadow(radius: 4)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
    }

    private var recenterButton: some View {
        HStack {
            Spacer()
            if !camera.followsUserLocation {
                Button {
                    withAnimation(.smooth) { camera = .userLocation(followsHeading: true, fallback: .automatic) }
                } label: {
                    Image(systemName: "location.north.line.fill")
                        .font(.title3.weight(.semibold))
                        .frame(width: 50, height: 50)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Auf mich zentrieren")
            }
        }
        .animation(.snappy, value: camera.followsUserLocation)
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Minimieren")
            Spacer()
            if let journey = model.navJourney {
                Button {
                    withAnimation(.smooth) { camera = .fitting(journey.allPoints) }
                } label: {
                    Image(systemName: "map")
                        .font(.headline)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ganze Route zeigen")
            }
        }
    }

    // MARK: Unten

    private func bottomPanel(_ journey: Journey) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.25))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 6)

            TimelineView(.periodic(from: .now, by: 10)) { context in
                arrivalRow(journey, now: context.date)
            }
            .padding(.horizontal, 18)

            if expanded {
                ScrollView {
                    JourneyTimeline(journey: journey, currentLeg: model.navState?.legIndex, state: model.navState, guide: model.walkGuide)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    controls
                        .padding(.horizontal, 18)
                        .padding(.bottom, 12)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 430)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                controls
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color(white: 0.06).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Surface.stroke))
                .shadow(color: .black.opacity(0.6), radius: 20, y: -4)
        )
        .offset(y: max(-40, min(80, drag)))
        .gesture(
            DragGesture()
                .updating($drag) { value, state, _ in state = value.translation.height * 0.4 }
                .onEnded { value in
                    withAnimation(.spring(duration: 0.4)) {
                        if value.translation.height < -30 { expanded = true }
                        if value.translation.height > 30 { expanded = false }
                    }
                }
        )
        .onTapGesture {
            if !expanded { withAnimation(.spring(duration: 0.4)) { expanded = true } }
        }
        .padding(.bottom, 4)
    }

    private func arrivalRow(_ journey: Journey, now: Date) -> some View {
        let arrival = model.navState?.arrivalETA ?? journey.arrival ?? now
        let remaining = max(0, arrival.timeIntervalSince(now))
        let delay = journey.plannedArrival.map { Int((arrival.timeIntervalSince($0) / 60).rounded()) } ?? 0
        return VStack(spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Formatting.clock(arrival))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(delay >= 2 ? Palette.delay : (journey.isRealtime ? Palette.live : .primary))
                    Text("Ankunft" + (delay != 0 ? " (\(delay > 0 ? "+" : "")\(delay))" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                stat(JourneyCard.durationText(remaining), "Dauer")
                Spacer()
                stat(journey.destinationName, "Ziel")
                    .frame(maxWidth: 120)
            }
            ProgressView(value: model.navState?.progress ?? 0)
                .tint(Palette.accent)
                .animation(.smooth, value: model.navState?.progress)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        @Bindable var model = model
        let headphones = SpeechService.headphoneName
        return HStack(spacing: 10) {
            Button {
                model.settings.voiceWalking.toggle()
                if model.settings.voiceWalking {
                    model.speech.speak("Sprachansagen an.")
                } else {
                    model.speech.stop()
                }
            } label: {
                Label(
                    model.settings.voiceWalking ? "Ansagen an" : "Ansagen aus",
                    systemImage: model.settings.voiceWalking ? (headphones != nil ? "airpods" : "speaker.wave.2.fill") : "speaker.slash.fill"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color.white.opacity(model.settings.voiceWalking ? 0.16 : 0.07)))
            }
            .buttonStyle(.pressable)

            Button {
                Task { await model.searchAlternatives(automatic: false); model.showAlternatives = true }
            } label: {
                Label("Alternativen", systemImage: "arrow.triangle.branch")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
            }
            .buttonStyle(.pressable)

            Button {
                confirmEnd = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Palette.cancel))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Navigation beenden")
        }
        .labelStyle(CompactLabelStyle())
    }
}

// MARK: - Anweisung

/// Große Anweisungskarte oben.
struct InstructionCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let journey = model.navJourney, let state = model.navState {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                content(journey: journey, state: state, now: context.date)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(tint(journey: journey, state: state).gradient)
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
            )
            .animation(.smooth, value: state.legIndex)
            .animation(.smooth, value: state.nextInstruction)
        }
    }

    private func tint(journey: Journey, state: NavState) -> Color {
        guard let leg = journey.legs[safe: state.legIndex], state.phase != .arrived else { return Palette.live.opacity(0.9) }
        if leg.isWalk { return Color(red: 0.08, green: 0.42, blue: 0.30) }
        return leg.mode.tint.mix(with: .black, by: 0.25)
    }

    @ViewBuilder
    private func content(journey: Journey, state: NavState, now: Date) -> some View {
        let leg = journey.legs[safe: state.legIndex]
        switch state.phase {
        case .arrived:
            row(symbol: "flag.checkered", big: "Angekommen", text: model.navigation?.destination.name ?? journey.destinationName, then: nil)
        case .walking:
            if let leg { walking(leg, journey: journey, state: state, now: now) }
        case .waiting:
            if let leg { waiting(leg, state: state, now: now) }
        case .riding:
            if let leg { riding(leg, journey: journey, state: state, now: now) }
        }
    }

    private func walking(_ leg: TripLeg, journey: Journey, state: NavState, now: Date) -> some View {
        let guide = model.walkGuide
        let instruction = state.nextInstruction.flatMap { index in guide?.instructions[safe: index] }
        let distance = state.instructionDistance ?? state.legRemaining
        let next = journey.legs[safe: state.legIndex + 1]
        var then: String?
        if let next, !next.isWalk, let departure = next.departure {
            then = "\(next.badgeLine) \(Formatting.countdown(departure, from: now))" + (next.origin.platform.map { " · \(next.mode.platformWord) \($0)" } ?? "")
        } else if let remaining = state.legRemaining {
            then = "Noch \(DistanceText.short(remaining)) bis \(leg.destination.name)"
        }
        return row(
            symbol: instruction?.symbol ?? "figure.walk",
            big: distance.map(DistanceText.short) ?? "\(leg.walkMinutes) Min",
            text: instruction?.text ?? "Zu Fuß zu \(leg.destination.name)",
            then: then,
            badge: state.offRoute ? "Neue Route …" : nil
        )
    }

    private func waiting(_ leg: TripLeg, state: NavState, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LineBadge(line: leg.badgeLine, mode: leg.mode, size: .large)
                VStack(alignment: .leading, spacing: 2) {
                    Text(leg.direction ?? leg.destination.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let platform = leg.origin.platform {
                            Text("\(leg.mode.platformWord) \(platform)")
                                .font(.subheadline.weight(.heavy))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(.white.opacity(leg.origin.hasPlatformChange ? 0.35 : 0.18)))
                        }
                        Text(leg.origin.name).font(.subheadline).lineLimit(1).opacity(0.85)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline) {
                if let departure = leg.departure {
                    Text(leg.isCancelled ? "Fällt aus" : Formatting.countdown(departure, from: now))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(leg.isCancelled ? "" : "Abfahrt \(Formatting.clock(departure))" + (leg.origin.delayMinutes > 0 ? " (+\(leg.origin.delayMinutes))" : ""))
                        .font(.subheadline)
                        .opacity(0.85)
                }
                Spacer()
                Button {
                    model.confirmBoarded()
                } label: {
                    Label("Eingestiegen", systemImage: "checkmark")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(0.2)))
                }
                .buttonStyle(.pressable)
            }
            if leg.isRealtime {
                HStack(spacing: 4) {
                    LiveDot(color: .white)
                    Text("Echtzeit").font(.caption.weight(.semibold))
                }
                .opacity(0.85)
            } else {
                Text("Keine Echtzeit – Fahrplanzeit").font(.caption).opacity(0.75)
            }
        }
        .foregroundStyle(.white)
    }

    private func riding(_ leg: TripLeg, journey: Journey, state: NavState, now: Date) -> some View {
        let remainingStops = state.stopsRemaining ?? max(0, leg.stops.count - 1)
        let eta = state.legETA ?? leg.arrival
        let nextStop = state.nextStopIndex.flatMap { leg.stops[safe: $0] }
        let after = journey.legs[safe: state.legIndex + 1]
        var then: String?
        if let after {
            if after.isWalk, let transit = journey.legs[safe: state.legIndex + 2], !transit.isWalk {
                then = "Dann \(after.walkMinutes) Min zu Fuß zu \(transit.badgeLine)"
            } else if after.isWalk {
                then = "Dann \(after.walkMinutes) Min zu Fuß"
            } else {
                then = "Dann \(after.badgeLine)" + (after.origin.platform.map { " · \(after.mode.platformWord) \($0)" } ?? "")
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LineBadge(line: leg.badgeLine, mode: leg.mode, size: .regular)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aussteigen: \(leg.destination.name)")
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let nextStop, remainingStops > 1 {
                        Text("Nächster Halt: \(nextStop.name)").font(.subheadline).opacity(0.85).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(remainingStops <= 1 ? "Nächster Halt" : "\(remainingStops) Halte")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                if let eta {
                    Text("\(Formatting.countdown(eta, from: now)) · \(Formatting.clock(eta))")
                        .font(.headline)
                        .monospacedDigit()
                        .opacity(0.9)
                }
                Spacer()
                if let remaining = state.legRemaining {
                    Text(DistanceText.short(remaining)).font(.subheadline.weight(.semibold)).opacity(0.85)
                }
            }
            ProgressView(value: state.legProgress)
                .tint(.white)
            HStack(spacing: 6) {
                Image(systemName: state.isGPS ? "location.fill" : "clock")
                Text(state.isGPS ? deltaText(state.scheduleDelta) : "Position nach Fahrplan")
                if let then {
                    Text("·")
                    Text(then).lineLimit(1)
                }
            }
            .font(.caption.weight(.semibold))
            .opacity(0.85)
        }
        .foregroundStyle(.white)
    }

    private func deltaText(_ delta: TimeInterval?) -> String {
        guard let delta else { return "GPS live" }
        let minutes = Int((delta / 60).rounded())
        if minutes >= 1 { return "GPS · \(minutes) Min später" }
        if minutes <= -1 { return "GPS · \(-minutes) Min früher" }
        return "GPS · pünktlich"
    }

    private func row(symbol: String, big: String, text: String, then: String?, badge: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 42, weight: .bold))
                    .frame(width: 56)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(big)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(text)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            if let badge {
                Label(badge, systemImage: "arrow.triangle.2.circlepath").font(.caption.weight(.bold))
            }
            if let then {
                Text(then)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.black.opacity(0.25)))
            }
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Probleme

struct ProblemsBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let problem = model.navProblems.first(where: \.isSevere) ?? model.navProblems.first {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: problem.symbol)
                    .font(.title3.weight(.bold))
                    .symbolEffect(.pulse, isActive: problem.isSevere)
                VStack(alignment: .leading, spacing: 3) {
                    Text(problem.title).font(.headline)
                    Text(problem.detail).font(.caption).opacity(0.9).lineLimit(3)
                }
                Spacer(minLength: 0)
                if problem.kind != .platformChange {
                    Button {
                        Task { await model.searchAlternatives(automatic: false); model.showAlternatives = true }
                    } label: {
                        if model.navAlternativesLoading {
                            ProgressView().tint(.white)
                        } else {
                            Text("Alternativen").font(.caption.weight(.bold))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(.white.opacity(0.22)))
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill((problem.isSevere ? Palette.cancel : Palette.delay).gradient)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: - Alternativen

struct AlternativesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let problem = model.navProblems.first(where: \.isSevere) {
                            Label(problem.title, systemImage: problem.symbol)
                                .font(.headline)
                                .foregroundStyle(Palette.cancel)
                        }
                        if model.navAlternativesLoading && model.navAlternatives.isEmpty {
                            ForEach(0..<3, id: \.self) { _ in SkeletonRow().glassCard(cornerRadius: 22) }
                        } else if model.navAlternatives.isEmpty {
                            StateCard(
                                symbol: "arrow.triangle.branch",
                                title: "Keine Alternative gefunden",
                                message: "Versuch es gleich noch einmal oder schalte in den Optionen mehr Verkehrsmittel frei.",
                                actionTitle: "Erneut suchen",
                                action: { Task { await model.searchAlternatives(automatic: false) } }
                            )
                        } else {
                            Text("Sortiert nach Ankunft. Live-Daten inklusive.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(model.navAlternatives.enumerated()), id: \.element.id) { index, journey in
                                Button {
                                    Task { await model.acceptAlternative(journey) }
                                } label: {
                                    JourneyCard(journey: journey, highlight: index == 0 ? "Schnellste Alternative" : nil)
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Alternativen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Aktualisieren", systemImage: "arrow.clockwise") {
                        Task { await model.searchAlternatives(automatic: false) }
                    }
                    .disabled(model.navAlternativesLoading)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

// MARK: - Schwebende Navigation

/// Kleine Leiste über den Tabs, solange eine Navigation läuft.
struct NavigationPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let journey = model.navJourney, let state = model.navState, !model.showNavigation {
            Button {
                model.showNavigation = true
            } label: {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    HStack(spacing: 10) {
                        Image(systemName: symbol(journey, state))
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Palette.accent.gradient))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(journey, state, now: context.date)).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("Ankunft \(Formatting.clock(state.arrivalETA ?? journey.arrival ?? context.date)) · \(journey.destinationName)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if !model.navProblems.filter(\.isSevere).isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.cancel)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    private func symbol(_ journey: Journey, _ state: NavState) -> String {
        guard let leg = journey.legs[safe: state.legIndex] else { return "flag.checkered" }
        return leg.isWalk ? "figure.walk" : leg.mode.symbol
    }

    private func title(_ journey: Journey, _ state: NavState, now: Date) -> String {
        guard let leg = journey.legs[safe: state.legIndex] else { return "Angekommen" }
        switch state.phase {
        case .walking: return "Zu Fuß zu \(leg.destination.name)"
        case .waiting: return "\(leg.badgeLine) \(leg.departure.map { Formatting.countdown($0, from: now) } ?? "")"
        case .riding: return "Aussteigen: \(leg.destination.name)"
        case .arrived: return "Angekommen"
        }
    }
}

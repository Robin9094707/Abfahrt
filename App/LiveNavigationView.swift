import MapKit
import SwiftUI

/// Vollbild-Navigation wie in Karten-Apps: Anweisung oben, Karte, Ankunft und Zeitstrahl unten.
struct LiveNavigationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var overview = false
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
                    InstructionCard()
                    ProblemsBanner()
                    HStack(alignment: .top) {
                        Spacer()
                        controlColumn(journey)
                    }
                    Spacer(minLength: 0)
                    bottomPanel(journey)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            } else {
                StateCard(symbol: "flag.checkered", title: "Keine Navigation", message: "Plane im Tab „Route“ eine Verbindung und starte die Navigation.")
                    .padding()
            }
        }
        .preferredColorScheme(.dark)
        .animation(.snappy, value: model.navProblems.map(\.id))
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
            model.updateNavigation(with: model.location.current)
            await model.refreshNavigation(force: true)
        }
        .onChange(of: model.navigation == nil) { _, ended in
            if ended { dismiss() }
        }
        .onChange(of: model.navState?.phase) { _, _ in follow(animated: true) }
    }

    // MARK: Karte

    private var followsHeading: Bool {
        model.navState?.phase == .walking
    }

    private func follow(animated: Bool) {
        guard !overview else { return }
        let position = MapCameraPosition.userLocation(followsHeading: followsHeading, fallback: .automatic)
        if animated {
            withAnimation(.smooth(duration: 0.6)) { camera = position }
        } else {
            camera = position
        }
    }

    private func map(_ journey: Journey) -> some View {
        Map(position: $camera) {
            JourneyMapContent(journey: journey, currentLeg: model.navState?.legIndex, guide: model.walkGuide)
            UserAnnotation()
            if let state = model.navState, state.phase == .riding, !state.isGPS || state.awayFromVehicle,
               let position = state.position, let leg = journey.legs[safe: state.legIndex] {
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
            MapCompass().mapControlVisibility(.hidden)
            MapPitchToggle().mapControlVisibility(.hidden)
        }
        .onMapCameraChange(frequency: .onEnd) { _ in
            if !camera.followsUserLocation, camera.positionedByUser { overview = false }
        }
    }

    /// Schwebende Knöpfe rechts: Übersicht/Folgen und Ansagen.
    private func controlColumn(_ journey: Journey) -> some View {
        let following = camera.followsUserLocation
        let voice = model.settings.voiceWalking
        return VStack(spacing: 0) {
            Button {
                if following {
                    overview = true
                    withAnimation(.smooth(duration: 0.6)) { camera = .fitting(journey.allPoints) }
                } else {
                    overview = false
                    follow(animated: true)
                }
            } label: {
                Image(systemName: following ? "point.topleft.down.to.point.bottomright.curvepath" : "location.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(following ? "Ganze Route zeigen" : "Mir folgen")
            Divider().frame(width: 30)
            Button {
                model.settings.voiceWalking.toggle()
                if model.settings.voiceWalking {
                    model.speech.speak("Sprachansagen an.")
                } else {
                    model.speech.stop()
                }
            } label: {
                Image(systemName: voice ? (SpeechService.headphoneName != nil ? "airpods" : "speaker.wave.2.fill") : "speaker.slash.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(voice ? Palette.accent : .primary)
                    .frame(width: 48, height: 48)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(voice ? "Ansagen ausschalten" : "Ansagen einschalten")
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .animation(.snappy, value: following)
    }

    // MARK: Unten

    private func bottomPanel(_ journey: Journey) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.25))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 8)

            TimelineView(.periodic(from: .now, by: 10)) { context in
                arrivalRow(journey, now: context.date)
            }
            .padding(.horizontal, 18)

            if expanded {
                ScrollView {
                    JourneyTimeline(journey: journey, currentLeg: model.navState?.legIndex, state: model.navState, guide: model.walkGuide)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 380)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            controls
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color(white: 0.06).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Surface.stroke))
                .shadow(color: .black.opacity(0.6), radius: 20, y: -4)
        )
        .offset(y: max(-30, min(60, drag)))
        .gesture(
            DragGesture()
                .updating($drag) { value, state, _ in state = value.translation.height * 0.35 }
                .onEnded { value in
                    withAnimation(.spring(duration: 0.4)) {
                        if value.translation.height < -30 { expanded = true }
                        if value.translation.height > 30 { expanded = false }
                    }
                }
        )
        .onTapGesture {
            withAnimation(.spring(duration: 0.4)) { expanded.toggle() }
        }
        .padding(.bottom, 4)
    }

    private func arrivalRow(_ journey: Journey, now: Date) -> some View {
        let arrival = model.navState?.arrivalETA ?? journey.arrival ?? now
        let remaining = max(0, arrival.timeIntervalSince(now))
        let delay = journey.plannedArrival.map { Int((arrival.timeIntervalSince($0) / 60).rounded()) } ?? 0
        let arrivalColor: Color = delay >= 2 ? Palette.delay : (journey.isRealtime ? Palette.live : .primary)
        return VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 0) {
                stat(Formatting.clock(arrival), "Ankunft" + (delay != 0 ? " \(delay > 0 ? "+" : "")\(delay)" : ""), color: arrivalColor)
                Spacer()
                stat(JourneyCard.durationText(remaining), "noch")
                Spacer()
                stat(remainingStops(journey), "Umstiege")
            }
            ProgressView(value: model.navState?.progress ?? 0)
                .tint(Palette.accent)
                .animation(.smooth, value: model.navState?.progress)
            HStack(spacing: 6) {
                Image(systemName: "flag.checkered")
                Text(model.navigation?.destination.name ?? journey.destinationName).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up")
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                Text(expanded ? "Weniger" : "Zeitstrahl")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
    }

    private func remainingStops(_ journey: Journey) -> String {
        let index = model.navState?.legIndex ?? 0
        let transit = journey.legs.enumerated().filter { $0.offset >= index && !$0.element.isWalk }.count
        return "\(max(0, transit - 1))"
    }

    private func stat(_ value: String, _ label: String, color: Color = .primary) -> some View {
        VStack(alignment: .center, spacing: 0) {
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Minimieren")

            Button {
                Task { await model.searchAlternatives(automatic: false); model.showAlternatives = true }
            } label: {
                HStack(spacing: 6) {
                    if model.navAlternativesLoading { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.triangle.branch") }
                    Text("Alternativen")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.pressable)

            Button {
                confirmEnd = true
            } label: {
                Text("Ende")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 80, height: 46)
                    .background(Capsule().fill(Palette.cancel))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Navigation beenden")
        }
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
        guard let leg = journey.legs[safe: state.legIndex], state.phase != .arrived else { return Palette.live.mix(with: .black, by: 0.3) }
        if leg.isWalk { return Color(red: 0.07, green: 0.40, blue: 0.30) }
        return leg.mode.tint.mix(with: .black, by: 0.3)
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

    private static func inText(_ date: Date, now: Date) -> String {
        let value = Formatting.countdown(date, from: now)
        return value == "jetzt" || value == "weg" || value.contains(":") ? value : "in \(value)"
    }

    // MARK: Zu Fuß

    @ViewBuilder
    private func walking(_ leg: TripLeg, journey: Journey, state: NavState, now: Date) -> some View {
        let guide = model.walkGuide?.legIndex == state.legIndex ? model.walkGuide : nil
        let next = journey.legs[safe: state.legIndex + 1]
        let nextChip: String? = {
            guard let next, !next.isWalk, let departure = next.departure else { return nil }
            return "\(next.badgeLine) \(Self.inText(departure, now: now))" + (next.origin.platform.map { " · \(next.mode.platformWord) \($0)" } ?? "")
        }()

        if let leaveAt = state.leaveAt, leaveAt > now.addingTimeInterval(60), state.legProgress < 0.1 {
            // Noch Zeit: Wann muss ich los?
            row(
                symbol: "figure.walk.departure",
                big: "Losgehen \(Self.inText(leaveAt, now: now))",
                text: "\(leg.walkMinutes) Min zu Fuß zu \(leg.destination.name) · um \(Formatting.clock(leaveAt))",
                then: nextChip
            )
        } else if let index = state.nextInstruction, let instruction = guide?.instructions[safe: index] {
            let following = state.followingInstruction.flatMap { guide?.instructions[safe: $0] }
            row(
                symbol: instruction.symbol,
                big: state.instructionDistance.map(DistanceText.short) ?? "",
                text: instruction.text,
                then: following.map { "Dann: \($0.text)" } ?? nextChip,
                badge: state.offRoute ? "Route wird neu berechnet …" : (state.hasLocation ? nil : "Standort aus – Anweisungen ohne Position")
            )
        } else {
            row(
                symbol: "figure.walk",
                big: state.legRemaining.map(DistanceText.short) ?? "\(leg.walkMinutes) Min",
                text: "Zu Fuß zu \(leg.destination.name)",
                then: nextChip,
                badge: state.hasLocation ? nil : "Standort aus – nach Fahrplan"
            )
        }
    }

    // MARK: An der Haltestelle

    private func waiting(_ leg: TripLeg, state: NavState, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LineBadge(line: leg.badgeLine, mode: leg.mode, size: .large)
                VStack(alignment: .leading, spacing: 3) {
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

            if leg.isCancelled {
                Text("Fällt aus")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
            } else if state.departurePassed {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Abfahrt vorbei")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("Es wurde keine Fahrt erkannt. Bist du eingestiegen?")
                        .font(.subheadline)
                        .opacity(0.9)
                    HStack(spacing: 8) {
                        cardButton("Eingestiegen", symbol: "checkmark") { model.confirmBoarded() }
                        cardButton("Alternativen", symbol: "arrow.triangle.branch") {
                            Task { await model.searchAlternatives(automatic: false); model.showAlternatives = true }
                        }
                    }
                }
            } else if let departure = leg.departure {
                HStack(alignment: .firstTextBaseline) {
                    Text(Formatting.countdown(departure, from: now))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("Abfahrt \(Formatting.clock(departure))" + (leg.origin.delayMinutes > 0 ? " (+\(leg.origin.delayMinutes))" : ""))
                        .font(.subheadline)
                        .opacity(0.85)
                    Spacer()
                    if departure.timeIntervalSince(now) < 180 {
                        cardButton("Eingestiegen", symbol: "checkmark") { model.confirmBoarded() }
                    }
                }
            }

            HStack(spacing: 6) {
                if leg.isRealtime {
                    LiveDot(color: .white)
                    Text("Echtzeit")
                } else {
                    Image(systemName: "clock")
                    Text("Fahrplanzeit")
                }
                if let distance = state.legRemaining, distance > 60 {
                    Text("·")
                    Text("noch \(DistanceText.short(distance)) bis zur Haltestelle")
                }
            }
            .font(.caption.weight(.semibold))
            .opacity(0.85)
        }
        .foregroundStyle(.white)
    }

    // MARK: Im Fahrzeug

    private func riding(_ leg: TripLeg, journey: Journey, state: NavState, now: Date) -> some View {
        let remainingStops = state.stopsRemaining ?? max(1, leg.stops.count - 1)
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
        let exitNow = eta.map { $0.timeIntervalSince(now) < 45 } ?? false
        let headline = exitNow && remainingStops <= 1 ? "Jetzt aussteigen" : (remainingStops <= 1 ? "Nächster Halt" : "Noch \(remainingStops) Halte")

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LineBadge(line: leg.badgeLine, mode: leg.mode, size: .regular)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ausstieg: \(leg.destination.name)")
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let nextStop, remainingStops > 1 {
                        Text("Nächster Halt: \(nextStop.name)").font(.subheadline).opacity(0.85).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(headline)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if let eta {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(Self.inText(eta, now: now)).font(.headline).monospacedDigit()
                        Text(Formatting.clock(eta)).font(.caption).monospacedDigit().opacity(0.8)
                    }
                }
            }
            ProgressView(value: state.legProgress)
                .tint(.white)
            if state.awayFromVehicle {
                HStack(spacing: 8) {
                    Image(systemName: "location.slash.fill")
                    Text("Du bist nicht auf der Strecke von \(leg.badgeLine).").lineLimit(2)
                    Spacer(minLength: 4)
                    cardButton("Nicht drin", symbol: "xmark") { model.notBoarded() }
                }
                .font(.caption.weight(.semibold))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: state.isGPS ? "location.fill" : "clock")
                    Text(statusText(state))
                    if let then {
                        Text("·")
                        Text(then).lineLimit(1)
                    }
                }
                .font(.caption.weight(.semibold))
                .opacity(0.85)
            }
        }
        .foregroundStyle(.white)
    }

    private func statusText(_ state: NavState) -> String {
        guard state.hasLocation else { return "Ohne Standort – nach Fahrplan" }
        guard state.isGPS else { return "Suche GPS …" }
        guard let delta = state.scheduleDelta else { return "GPS live" }
        let minutes = Int((delta / 60).rounded())
        if minutes >= 1 { return "\(minutes) Min später als geplant" }
        if minutes <= -1 { return "\(-minutes) Min früher als geplant" }
        return "pünktlich"
    }

    private func cardButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(.white.opacity(0.22)))
        }
        .buttonStyle(.pressable)
    }

    private func row(symbol: String, big: String, text: String, then: String?, badge: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .bold))
                    .frame(width: 54)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    if !big.isEmpty {
                        Text(big)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText())
                    }
                    Text(text)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            if let badge {
                Label(badge, systemImage: "info.circle.fill").font(.caption.weight(.bold)).opacity(0.9)
            }
            if let then {
                Text(then)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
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
                            Text("Nach Ankunft sortiert · Prognosen, soweit verfügbar")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(model.navAlternatives.enumerated()), id: \.element.id) { index, journey in
                                Button {
                                    Task { await model.acceptAlternative(journey) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Label(model.alternativeAdvice(journey), systemImage: "arrow.triangle.branch")
                                            .font(.subheadline.weight(.semibold))
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        JourneyCard(journey: journey, highlight: index == 0 ? "Früheste Ankunft" : nil)
                                    }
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

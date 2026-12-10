import SwiftUI
import TrafficCore

/// Map-first screen: Google's map fills the top, a "Where to?" bar floats over it, and the
/// Easy Lane card (advice, speed, delay, limit, Start) sits below the map so Google's logo
/// stays visible. Everything else is in Settings.
struct ContentView: View {
    @EnvironmentObject private var trip: TripViewModel
    @State private var followMe = true
    @State private var showSettings = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                mapArea
                searchBar
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
            card
                .sheet(isPresented: $showSettings) {
                    SettingsView().environmentObject(trip)
                }
        }
        .sheet(isPresented: Binding(get: { !trip.acceptedSafetyNotice }, set: { _ in })) {
            SafetyNotice { trip.acceptedSafetyNotice = true }
                .interactiveDismissDisabled()
        }
    }

    // MARK: Map

    @ViewBuilder private var mapArea: some View {
        if trip.hasKey {
            ZStack {
                TrafficMapView(me: trip.myCoordinate, spans: trip.routeSpans, hasTraffic: trip.routeHasTraffic,
                               jam: trip.jamPoint, jamTitle: trip.jamTitle, jamCaption: trip.jamCaption,
                               following: $followMe)
                    .ignoresSafeArea(edges: .top)
                if let mph = trip.suggestedMph {
                    SpeedBadge(mph: mph)
                        .padding(.leading, 12)
                        .padding(.bottom, 36) // clear of the Google logo
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                if !followMe {
                    Button { followMe = true } label: {
                        Image(systemName: "location.fill")
                            .font(.title2)
                            .frame(width: 52, height: 52)
                            .background(.regularMaterial, in: Circle())
                            .shadow(radius: 3)
                    }
                    .accessibilityLabel("Re-center on you")
                    .padding(.trailing, 12)
                    .padding(.bottom, 36)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        } else {
            Text("Add your key to Secrets.xcconfig to see the map.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.secondarySystemBackground))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin.circle.fill").foregroundStyle(.red).font(.title3)
            TextField("Where to?", text: $trip.destination)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($searchFocused)
                .disabled(trip.running)
                .onSubmit { if !trip.running { trip.start() } }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.leading, 14)
        .padding(.vertical, 2)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }

    // MARK: Easy Lane card

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(trip.headline)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.6)
                .lineLimit(2)
            if !trip.detail.isEmpty {
                Text(trip.detail).font(.body).foregroundStyle(.secondary)
            }
            if trip.laneHint {
                Label("Move to the right lane when it's safe", systemImage: "arrow.right").font(.headline)
            }
            if let message = trip.errorMessage {
                Text(message).font(.subheadline).foregroundStyle(.red)
            }
            HStack(spacing: 8) {
                stat(trip.currentMph.map(String.init) ?? "--", "mph now")
                stat(trip.lastDelayText, "delay")
                HStack(spacing: 4) {
                    stepButton("minus", "Lower the speed limit") { trip.speedLimitMph = max(25, trip.speedLimitMph - 5) }
                    VStack(spacing: 0) {
                        Text("\(trip.speedLimitMph)").font(.title3.bold()).monospacedDigit()
                        Text("limit").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    stepButton("plus", "Raise the speed limit") { trip.speedLimitMph = min(85, trip.speedLimitMph + 5) }
                }
                .padding(8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .frame(minWidth: 130, maxWidth: .infinity)
            }
            Group {
                if trip.running {
                    Button(role: .destructive) { trip.stop() } label: {
                        Text("Stop").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .tint(.red)
                } else {
                    Button { searchFocused = false; trip.start() } label: {
                        Text("Start").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .disabled(!trip.acceptedSafetyNotice)
                }
            }
            .buttonStyle(.borderedProminent)
            HStack(spacing: 14) {
                legend(Color(uiColor: TrafficMapView.routeColor), "Route")
                legend(Color(uiColor: TrafficMapView.slowColor), "Slow")
                legend(Color(uiColor: TrafficMapView.jamColor), "Jam")
                Spacer()
                Text("Traffic data: Google Maps").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .shadow(color: .black.opacity(0.15), radius: 8, y: -3)
        .accessibilityElement(children: .contain)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(minWidth: 80, maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func stepButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.bold()).frame(width: 32, height: 32)
                .background(Color(.tertiarySystemBackground), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 18, height: 5)
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Voice, testing buttons, call counts and the log: things not needed while driving.
private struct SettingsView: View {
    @EnvironmentObject private var trip: TripViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip") {
                    Toggle("Voice prompts", isOn: $trip.voiceOn)
                }
                Section("Google calls used") {
                    LabeledContent("Pro", value: "\(trip.proUsed.day)/\(trip.budget.limits.daily[.pro] ?? 0) today, \(trip.proUsed.month)/\(trip.budget.limits.monthly[.pro] ?? 0) month")
                    LabeledContent("Enterprise", value: "\(trip.enterpriseUsed.day)/\(trip.budget.limits.daily[.enterprise] ?? 0) today, \(trip.enterpriseUsed.month)/\(trip.budget.limits.monthly[.enterprise] ?? 0) month")
                }
                Section {
                    Button("Check delay now") { trip.checkNow() }.disabled(!trip.running)
                    Button("Locate jam now (1 Enterprise call)") { trip.locateNow() }.disabled(!trip.running)
                } header: {
                    Text("Testing (passenger only)")
                }
                if !trip.log.isEmpty {
                    Section("Log") {
                        ForEach(Array(trip.log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct SafetyNotice: View {
    let accept: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before you drive").font(.largeTitle.bold())
            Text("EasyLane only ever suggests easing off. It never asks you to speed up, and never below 5 mph under the limit you set.")
            Text("Follow road signs, traffic and conditions first. Set it up before you drive, and don't touch the phone while moving.")
            Text("Testing buttons are for a passenger.")
            Spacer()
            Button("I understand", action: accept)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        }
        .padding()
    }
}

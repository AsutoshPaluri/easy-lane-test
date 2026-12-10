import SwiftUI
import TrafficCore

struct ContentView: View {
    @EnvironmentObject private var trip: TripViewModel
    @State private var followMe = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                mapArea
                    .frame(height: 320)
                form
            }
            .navigationTitle("EasyLane")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: Binding(get: { !trip.acceptedSafetyNotice }, set: { _ in })) {
            SafetyNotice { trip.acceptedSafetyNotice = true }
                .interactiveDismissDisabled()
        }
    }

    /// Google's map with live traffic, your route colored by traffic, the jam pin, and the
    /// suggested speed. Needs the key (GMSServices is set up only when there is one).
    @ViewBuilder private var mapArea: some View {
        if trip.hasKey {
            ZStack {
                TrafficMapView(me: trip.myCoordinate, spans: trip.routeSpans, hasTraffic: trip.routeHasTraffic,
                               jam: trip.jamPoint, jamCaption: trip.jamCaption, following: $followMe)
                if let mph = trip.suggestedMph {
                    SpeedBadge(mph: mph)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if !followMe {
                    Button("Re-center") { followMe = true }
                        .buttonStyle(.borderedProminent)
                        .padding(.trailing, 10)
                        .padding(.bottom, 40) // clear of the Google logo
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

    private var form: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(trip.headline)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.5)
                        .lineLimit(2)
                    if !trip.detail.isEmpty {
                        Text(trip.detail).font(.title3).foregroundStyle(.secondary)
                    }
                    if trip.laneHint {
                        Label("Move to the right lane when it's safe", systemImage: "arrow.right")
                            .font(.headline)
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }

            Section("Trip") {
                TextField("Destination (address or lat,lng)", text: $trip.destination)
                    .textInputAutocapitalization(.never)
                    .disabled(trip.running)
                Stepper("Speed limit: \(trip.speedLimitMph) mph", value: $trip.speedLimitMph, in: 25...85, step: 5)
                Toggle("Voice prompts", isOn: $trip.voiceOn)
                if trip.running {
                    Button("Stop trip", role: .destructive) { trip.stop() }
                } else {
                    Button("Start trip") { trip.start() }
                        .disabled(!trip.acceptedSafetyNotice)
                }
            }

            if let message = trip.errorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }

            Section("Now") {
                LabeledContent("Your speed", value: trip.currentMph.map { "\($0) mph" } ?? "-")
                LabeledContent("Traffic delay", value: trip.lastDelayText)
                LabeledContent("Pro calls", value: "\(trip.proUsed.day)/\(trip.budget.limits.daily[.pro] ?? 0) today, \(trip.proUsed.month)/\(trip.budget.limits.monthly[.pro] ?? 0) month")
                LabeledContent("Enterprise calls", value: "\(trip.enterpriseUsed.day)/\(trip.budget.limits.daily[.enterprise] ?? 0) today, \(trip.enterpriseUsed.month)/\(trip.budget.limits.monthly[.enterprise] ?? 0) month")
            }

            Section("Testing (passenger only)") {
                Button("Check delay now") { trip.checkNow() }.disabled(!trip.running)
                Button("Locate jam now (1 Enterprise call)") { trip.locateNow() }.disabled(!trip.running)
            }

            if !trip.log.isEmpty {
                Section("Log") {
                    ForEach(Array(trip.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospaced())
                    }
                }
            }

            Section {
                Text("Traffic data: Google Maps").font(.footnote).foregroundStyle(.secondary)
            }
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

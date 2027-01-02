import SwiftUI

struct AnnualPassView: View {
    @Environment(AppState.self) private var appState
    @State private var showDisneyExpiry = false
    @State private var showUniversalExpiry = false
    @State private var showSeaWorldExpiry = false
    @State private var notificationScheduled = false

    var body: some View {
        Form {
            if appState.selectedResort == .disney {
                Section("Disney Annual Pass") {
                    Picker("Pass Tier", selection: Bindable(appState).disneyPassTier) {
                        ForEach(DisneyPassTier.allCases, id: \.self) { tier in
                            Text(tier.rawValue).tag(tier)
                        }
                    }
                    if appState.disneyPassTier != .none {
                        Toggle("Set Expiry Date", isOn: $showDisneyExpiry.animation())
                            .onAppear { showDisneyExpiry = appState.disneyPassExpiry != nil }
                        if showDisneyExpiry {
                            DatePicker("Expiry", selection: Binding(
                                get: { appState.disneyPassExpiry ?? Date() },
                                set: { appState.disneyPassExpiry = $0 }
                            ), displayedComponents: .date)
                            if let expiry = appState.disneyPassExpiry {
                                let days = Calendar.current.dateComponents([.day], from: .now, to: expiry).day ?? 0
                                Text(days > 0 ? "Expires in \(days) days" : "Expired")
                                    .font(.caption).foregroundStyle(days <= 30 ? .red : .secondary)
                            }
                            Button("Remind Me 30 Days Before Renewal") {
                                if let expiry = appState.disneyPassExpiry {
                                    let reminderDate = Calendar.current.date(byAdding: .day, value: -30, to: expiry)!
                                    NotificationService.shared.schedulePassRenewalReminder(resort: "Disney", passName: appState.disneyPassTier.rawValue, date: reminderDate)
                                    notificationScheduled = true
                                }
                            }
                            .font(.caption)
                            .disabled(appState.disneyPassExpiry == nil)
                        }
                    }
                }

                Section {
                    Toggle("Lightning Lane Multi Pass", isOn: Bindable(appState).hasLightningLane)
                    Toggle("DAS (Disability Access Service)", isOn: Bindable(appState).hasDAS)
                } header: {
                    Text("Disney Ride Access")
                } footer: {
                    Text("Lets \"Log Return Time\" offer the right pass type — DAS windows stay open until park close instead of expiring after an hour.")
                        .font(.caption)
                }
            }
            if appState.selectedResort == .universal {
                Section {
                    Picker("Pass Tier", selection: Bindable(appState).universalPassTier) {
                        ForEach(UniversalPassTier.pickerOptions(current: appState.universalPassTier), id: \.self) { tier in
                            Text(tier.displayName).tag(tier)
                        }
                    }
                    if appState.universalPassTier != .none {
                        Toggle("Includes Epic Universe", isOn: Bindable(appState).universalPassEpic)
                        Toggle("Includes Volcano Bay", isOn: Bindable(appState).universalPassVolcanoBay)
                        NavigationLink {
                            EpicReservationsView()
                        } label: {
                            Label("Epic Universe Reservations", systemImage: "ticket")
                        }
                        Toggle("Set Expiry Date", isOn: $showUniversalExpiry.animation())
                            .onAppear { showUniversalExpiry = appState.universalPassExpiry != nil }
                        if showUniversalExpiry {
                            DatePicker("Expiry", selection: Binding(
                                get: { appState.universalPassExpiry ?? Date() },
                                set: { appState.universalPassExpiry = $0 }
                            ), displayedComponents: .date)
                            if let expiry = appState.universalPassExpiry {
                                let days = Calendar.current.dateComponents([.day], from: .now, to: expiry).day ?? 0
                                Text(days > 0 ? "Expires in \(days) days" : "Expired")
                                    .font(.caption).foregroundStyle(days <= 30 ? .red : .secondary)
                            }
                            Button("Remind Me 30 Days Before Renewal") {
                                if let expiry = appState.universalPassExpiry {
                                    let reminderDate = Calendar.current.date(byAdding: .day, value: -30, to: expiry)!
                                    NotificationService.shared.schedulePassRenewalReminder(resort: "Universal", passName: appState.universalPassTier.displayName, date: reminderDate)
                                    notificationScheduled = true
                                }
                            }
                            .font(.caption)
                            .disabled(appState.universalPassExpiry == nil)
                        }
                    }
                } header: {
                    Text("Universal Annual Pass")
                } footer: {
                    if let status = EpicUniverseAccess.status(on: .now, tier: appState.universalPassTier,
                                                              hasEpic: appState.universalPassEpic) {
                        Text("Premier, Preferred, Power and Seasonal are now Platinum, Gold, Silver and Bronze. " + status)
                            .font(.caption)
                    }
                }

                Section {
                    Toggle("Universal Express Now", isOn: Binding(
                        get: { appState.universalExpressType == .expressNow },
                        set: { appState.universalExpressType = $0 ? .expressNow : .none }
                    ))
                    Toggle("AAP (Attraction Assistance Pass)", isOn: Bindable(appState).hasAAP)
                } header: {
                    Text("Universal Ride Access")
                } footer: {
                    Text("Lets \"Log Return Time\" offer the right pass type — AAP windows stay open until park close instead of expiring after an hour.")
                        .font(.caption)
                }
            }
            if appState.selectedResort == .seaworld {
                Section {
                    Picker("Pass Tier", selection: Bindable(appState).seaworldPassTier) {
                        ForEach(SeaWorldPassTier.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if appState.seaworldPassTier != .none {
                        Toggle("Set Expiry Date", isOn: $showSeaWorldExpiry.animation())
                            .onAppear { showSeaWorldExpiry = appState.seaworldPassExpiry != nil }
                        if showSeaWorldExpiry {
                            DatePicker("Expiry", selection: Binding(
                                get: { appState.seaworldPassExpiry ?? Date() },
                                set: { appState.seaworldPassExpiry = $0 }
                            ), displayedComponents: .date)
                            if let expiry = appState.seaworldPassExpiry {
                                let days = Calendar.current.dateComponents([.day], from: .now, to: expiry).day ?? 0
                                Text(days > 0 ? "Expires in \(days) days" : "Expired")
                                    .font(.caption).foregroundStyle(days <= 30 ? .red : .secondary)
                            }
                            Button("Remind Me 30 Days Before Renewal") {
                                if let expiry = appState.seaworldPassExpiry {
                                    let reminderDate = Calendar.current.date(byAdding: .day, value: -30, to: expiry)!
                                    NotificationService.shared.schedulePassRenewalReminder(resort: "SeaWorld", passName: appState.seaworldPassTier.rawValue, date: reminderDate)
                                    notificationScheduled = true
                                }
                            }
                            .font(.caption)
                            .disabled(appState.seaworldPassExpiry == nil)
                        }
                        Link(destination: BlockOutService.seaworldCalendarURL) {
                            Label("SeaWorld Blockout Dates", systemImage: "calendar.badge.exclamationmark")
                        }
                    }
                } header: {
                    Text("SeaWorld Annual Pass")
                } footer: {
                    if appState.seaworldPassTier == .bronze {
                        Text("Bronze has blockout dates; they show on the Crowd Calendar and Vacation Calendar. Aquatica has its own dates.")
                            .font(.caption)
                    } else if appState.seaworldPassTier != .none {
                        Text("No blockout dates on your tier — only Bronze has them.")
                            .font(.caption)
                    }
                }

                Section {
                    Toggle("RAP (Ride Accessibility Program)", isOn: Bindable(appState).hasRAP)
                } header: {
                    Text("SeaWorld Ride Access")
                } footer: {
                    Text("Enroll at Guest Services inside the park, then take your RAP sheet to a ride's entrance for a return time based on the current wait. ThrillTrack logs the time and reminds you — one return at a time.")
                        .font(.caption)
                }
            }
            Section {
                Button { DeepLinkRouter.shared.open(.passes) } label: {
                    Label("Pass Savings", systemImage: "dollarsign.arrow.circlepath")
                }
            } footer: {
                Text("Track tickets, parking, and discounts to see if your pass has paid for itself.")
                    .font(.caption)
            }
        }
        .navigationTitle("Annual Passes")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Reminder Set", isPresented: $notificationScheduled) {
            Button("OK") {}
        } message: {
            Text("You'll be notified 30 days before your pass expires.")
        }
    }
}

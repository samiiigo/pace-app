import SwiftUI

struct ActivityView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.calendar) private var calendar
    @State private var showingSyncInfo = false
    let lastSync: Date?
    let today: Date
    let source: PaceTab
    let onBack: () -> Void

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button(action: onBack) {
                        Label(source.rawValue, systemImage: "chevron.left")
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Back to \(source.rawValue)")
                    Spacer()
                    Button {
                        showingSyncInfo = true
                    } label: {
                        Image(systemName: "arrow.trianglehead.clockwise")
                            .frame(width: 44, height: 44)
                            .background(palette.card, in: Circle())
                            .overlay { Circle().strokeBorder(palette.border) }
                    }
                    .accessibilityLabel("Sync all sources now")
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Activity").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Canvas syncs, plan updates, and Outlook writes")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }

                if let lastSync {
                    let date = lastSync.formatted(.dateTime.month(.abbreviated).day())
                    SettingsGroup(calendar.isDate(lastSync, inSameDayAs: today) ? "Today · \(date)" : date) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Synced")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.success)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(palette.successBackground, in: Capsule())
                                Spacer()
                                Text(lastSync, format: .dateTime.hour().minute())
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(palette.secondary)
                            }
                            Text("Last successful sync").font(.headline)
                        }
                        .padding(16)
                    }
                } else {
                    SettingsGroup("Sync history") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No sync activity yet").font(.headline)
                            Text("Updates from connected sources will appear here.")
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background)
        .toolbar(.hidden, for: .navigationBar)
        .alert("Sync unavailable", isPresented: $showingSyncInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Canvas and Outlook are disconnected.")
        }
    }
}

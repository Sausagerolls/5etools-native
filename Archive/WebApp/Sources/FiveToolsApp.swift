import SwiftUI

@main
struct FiveToolsApp: App {
    @StateObject private var updater = ContentUpdater.shared

    init() {
        ContentUpdater.bundleRoot = SiteSchemeHandler.bundledSite
        ContentUpdater.include = SiteSchemeHandler.isIncluded
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .ignoresSafeArea(.container, edges: .bottom)
                .id(updater.generation) // reload the site after new content is installed
                .task { await updater.autoUpdateIfDue() }
        }
        #if os(macOS)
        .defaultSize(width: 1400, height: 900)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Content Updates…") { Task { await updater.update() } }
            }
        }
        #endif
        #if os(macOS)
        Settings {
            Form { ContentUpdateSettings(); ImageSettings(); SourceSettings() }
                .formStyle(.grouped).frame(width: 520, height: 640)
        }
        #endif
    }
}

struct ContentView: View {
    @State private var showSettings = UserDefaults.standard.bool(forKey: "showSettings")

    var body: some View {
        site
        #if os(iOS)
            // Small settings button; the site itself has no room in its own menus for app settings.
            .overlay(alignment: .bottomLeading) {
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 15))
                        .padding(9)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(.leading, 10)
                .padding(.bottom, 14)
                .opacity(0.75)
                .accessibilityLabel("App settings")
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    Form { ContentUpdateSettings(); ImageSettings(); SourceSettings() }
                        .navigationTitle("Settings")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
            }
        #endif
    }

    @ViewBuilder
    private var site: some View {
        // Launch argument `-startPage spells.html` opens a specific page (handy for testing).
        let page = UserDefaults.standard.string(forKey: "startPage")
        SiteWebView(startURL: page.flatMap { URL(string: "\(SiteSchemeHandler.scheme)://\(SiteSchemeHandler.host)/\($0)") }
                    ?? SiteSchemeHandler.homeURL)
    }
}

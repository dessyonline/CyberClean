import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Menü çubuğu açıksa pencere kapanınca uygulama arka planda kalır
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true)
    }
}

@main
struct CyberCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // Makro kullanmayan sabit örnekler (Komut Satırı Araçları ile derlenebilsin diye)
    private let model = CleanerModel.shared
    private let speed = SpeedModel.shared

    var body: some Scene {
        WindowGroup("CyberClean") {
            ContentView()
                .environmentObject(model)
                .environmentObject(speed)
                .frame(minWidth: 860, minHeight: 760)
                .tint(Cyber.cyan)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .environmentObject(model)
        }

        MenuBarExtra(isInserted: .constant(CleanerModel.menuBarEnabledAtLaunch)) {
            MenuBarView().environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

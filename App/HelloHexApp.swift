import SwiftUI
import UIKit
import Speech
import AVFoundation

final class AppRouter: ObservableObject {
    @Published var tab = 0
    @Published var autoDictate = false
    @Published var showDiagnostics = false
}

@main
struct HelloHexApp: App {
    @StateObject private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(router)
                .tint(Brand.accent)
                .onOpenURL { url in
                    switch url.host ?? "" {
                    case "dictate":
                        router.tab = 1
                        router.autoDictate = true
                    case "warm":
                        router.tab = 1
                        Task { await WarmSession.shared.enable() }
                    case "chat": router.tab = 0
                    case "keyboard": router.tab = 2
                    case "diagnostics":
                        router.tab = 2
                        router.showDiagnostics = true
                    default: break
                    }
                }
        }
    }
}

enum Permissions {
    static var granted: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioSession.sharedInstance().recordPermission == .granted
    }
    /// The keyboard can't show permission prompts, so the app asks once for both.
    static func request(_ done: ((Bool) -> Void)? = nil) {
        SFSpeechRecognizer.requestAuthorization { s in
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async { done?(s == .authorized && mic) }
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var router: AppRouter
    @State private var showWelcome = !SharedStore.shared.onboarded

    var body: some View {
        TabView(selection: $router.tab) {
            ChatHomeView().tabItem { Label("Chat", systemImage: "bubble.left.and.text.bubble.right.fill") }.tag(0)
            VoiceView().tabItem { Label("Voice", systemImage: "waveform") }.tag(1)
            KeyboardTabView().tabItem { Label("Keyboard", systemImage: "keyboard") }.tag(2)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .sheet(isPresented: $showWelcome) {
            WelcomeView { SharedStore.shared.onboarded = true; showWelcome = false }
        }
    }
}

struct WelcomeView: View {
    let done: () -> Void
    var body: some View {
        ZStack {
            Brand.wash.ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                ZStack {
                    Circle().fill(Brand.orb).frame(width: 120, height: 120).shadow(color: Brand.accent.opacity(0.35), radius: 24, y: 10)
                    Image(systemName: "waveform").font(.system(size: 46, weight: .bold)).foregroundColor(.white)
                }
                Text("Hello, I'm HelloHex").font(.system(size: 30, weight: .bold))
                Text("Your AI chat, AI keyboard and voice typing in one free app.")
                    .font(.system(size: 17)).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 30)
                VStack(alignment: .leading, spacing: 14) {
                    feature("bubble.left.and.text.bubble.right.fill", "Ask anything", "Chat, write, learn, create images")
                    feature("sparkles", "AI keyboard", "Reply, rewrite, tones, fix, translate in any app")
                    feature("waveform", "Talk instead of type", "Tap or hold the Hex key and speak")
                }
                .padding(.horizontal, 30)
                Spacer()
                Button(action: done) {
                    Text("Get started").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                        .background(Capsule().fill(Brand.ink))
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
    }

    private func feature(_ icon: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundColor(Brand.accent)
                .frame(width: 40, height: 40).background(Circle().fill(Brand.accentSoft))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(sub).font(.system(size: 14)).foregroundColor(.secondary)
            }
        }
    }
}

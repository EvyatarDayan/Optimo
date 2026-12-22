//
//  OptimoApp.swift
//  Optimo
//
//  Created by EVYATAR DAYAN on 2026-12-22.
//

import SwiftUI

@main
struct OptimoApp: App {
    @UIApplicationDelegateAdaptor(OptimoAppDelegate.self) private var appDelegate
    @State private var libraryStore = PhotoLibraryStore()
    @State private var analyzeStore = AnalyzeStore()
    @State private var settingsStore = SettingsStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(libraryStore)
                .environment(analyzeStore)
                .environment(settingsStore)
                .preferredColorScheme(settingsStore.darkModeEnabled ? .dark : .light)
        }
    }
}

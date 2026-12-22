//
//  MainTabView.swift
//  Optimo
//

import SwiftUI

/// App shell with a custom bottom menu.
/// Tabs: 0 Analyze, 1 News, 2 Library (center), 3 Santa, 4 Settings.
struct MainTabView: View {
    @State private var selectedTab = 2

    private let menuHeight: CGFloat = 40
    private let menuButtonSpacing: CGFloat = -48

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                tabContent
                    .frame(
                        width: geometry.size.width,
                        height: geometry.size.height - menuHeight
                    )
                    .clipped()

                customTabBar(width: geometry.size.width, bottomInset: geometry.safeAreaInsets.bottom)
            }
            .background {
                Color(.systemBackground)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var tabContent: some View {
        ZStack {
            tabRoot(AnalyzeView(), tab: 0)
            tabRoot(PlaceholderTabView(title: "News", systemImage: "newspaper.fill"), tab: 1)
            ContentView()
                .opacity(selectedTab == 2 ? 1 : 0)
                .allowsHitTesting(selectedTab == 2)
                .accessibilityHidden(selectedTab != 2)
            tabRoot(PlaceholderTabView(title: "Santa", systemImage: "gift.fill"), tab: 3)
            tabRoot(SettingsView(), tab: 4)
        }
    }

    private func tabRoot<Content: View>(_ content: Content, tab: Int) -> some View {
        content
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .accessibilityHidden(selectedTab != tab)
    }

    private func customTabBar(width: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 20,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 20
                )
                .fill(Color(.systemBackground))
                .frame(width: width, height: menuHeight)
                .shadow(color: Color.black.opacity(0.1), radius: 6, x: 0, y: -3)

                Rectangle()
                    .fill(Color(.systemBackground))
                    .frame(width: width)
                    .frame(height: bottomInset)
            }

            HStack(spacing: menuButtonSpacing) {
                TabBarButton(
                    icon: "chart.bar.fill",
                    label: "Analyze",
                    isSelected: selectedTab == 0,
                    action: { selectedTab = 0 }
                )

                TabBarButton(
                    icon: "newspaper.fill",
                    label: "News",
                    isSelected: selectedTab == 1,
                    action: { selectedTab = 1 }
                )

                TabBarButton(
                    icon: "photo.on.rectangle.angled",
                    label: "Library",
                    isSelected: selectedTab == 2,
                    action: { selectedTab = 2 }
                )

                TabBarButton(
                    icon: "gift.fill",
                    label: "Santa",
                    isSelected: selectedTab == 3,
                    action: { selectedTab = 3 }
                )

                TabBarButton(
                    icon: "gearshape.fill",
                    label: "Settings",
                    isSelected: selectedTab == 4,
                    action: { selectedTab = 4 }
                )
            }
            .frame(width: width, height: menuHeight)
        }
        .zIndex(1)
    }
}

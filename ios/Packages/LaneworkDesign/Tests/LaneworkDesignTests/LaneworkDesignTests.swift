import SwiftUI
import Testing

@testable import LaneworkDesign

struct AvatarBadgeTests {
    @Test func initialsUseFirstAndLastWord() {
        #expect(AvatarBadge.initials(for: "Phuong Phung") == "PP")
        #expect(AvatarBadge.initials(for: "ada lovelace king") == "AK")
        #expect(AvatarBadge.initials(for: "lanework") == "L")
        #expect(AvatarBadge.initials(for: "  ") == "?")
        #expect(AvatarBadge.initials(for: "") == "?")
    }

    @Test func accessibilityLabelNamesWaitingApprovals() {
        #expect(AvatarBadge.accessibilityLabel(name: "Phuong", count: 3) == "Approvals, 3 waiting")
        #expect(AvatarBadge.accessibilityLabel(name: "Phuong", count: 0) == "Phuong")
    }

    @Test func badgeTextCapsAt99() {
        #expect(AvatarBadge.badgeText(count: 0) == nil)
        #expect(AvatarBadge.badgeText(count: -1) == nil)
        #expect(AvatarBadge.badgeText(count: 7) == "7")
        #expect(AvatarBadge.badgeText(count: 100) == "99+")
    }
}

struct ShieldBadgeTests {
    @Test func accessibilityLabelNamesWaitingApprovals() {
        #expect(ShieldBadge.accessibilityLabel(count: 3) == "Approvals, 3 waiting")
        #expect(ShieldBadge.accessibilityLabel(count: 0) == "Approvals")
    }

    @Test func roundButtonsUseTheTouchTargetSize() {
        #expect(Hit.minimum == 44)
    }
}

struct TokenTests {
    @Test func spaceScaleIsAscending() {
        let scale = [Space.xs, Space.s, Space.sm, Space.m, Space.l, Space.xl, Space.xxl]
        #expect(scale == scale.sorted())
        #expect([Space.xs, Space.s, Space.sm, Space.m, Space.l] == [4, 8, 12, 16, 24])
    }

    @Test func settingsRowsAreCompactAndHittable() {
        #expect(SettingsMetrics.rowHeight == 48)
        #expect(SettingsMetrics.rowHeight >= Hit.minimum)
        #expect(SettingsMetrics.tileSide == 30)
        #expect(SettingsMetrics.profileIcon == 44)
        #expect(SettingsMetrics.profileHeight >= SettingsMetrics.profileIcon)
    }

    @Test func hitTargetIs44() {
        #expect(Hit.minimum == 44)
    }

    @Test func reduceMotionDisablesAnimation() {
        #expect(Motion.animation(reduceMotion: true) == nil)
        #expect(Motion.animation(reduceMotion: false) != nil)
    }
}

struct PageColourTests {
    private func rgba(_ color: UIColor) -> [CGFloat] {
        var red = CGFloat(0)
        var green = CGFloat(0)
        var blue = CGFloat(0)
        var alpha = CGFloat(0)
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }

    /// The page, the sheet background and the navigation bar are one colour: a sheet's elevated level
    /// must not turn the page grey while its bar stays black.
    @Test func pageIsTheSameInASheetAndOnAScreen() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let screen = UITraitCollection(userInterfaceStyle: style)
            let sheet = screen.modifyingTraits { $0.userInterfaceLevel = .elevated }
            let page = UIColor(Palette.page)
            #expect(rgba(page.resolvedColor(with: screen)) == rgba(page.resolvedColor(with: sheet)))
        }
    }

    @Test func tileTonesAreDistinct() {
        let colours = TileTone.allCases.map { rgba(UIColor($0.color)) }
        #expect(
            Set(colours.map { $0.map(\.description).joined(separator: ",") }).count == TileTone.allCases.count
        )
    }
}

struct ChatMetricsTests {
    @Test func bubblePaddingAndRadiusAreCompactAndEven() {
        #expect((10...14).contains(ChatMetrics.bubblePaddingH))
        #expect((6...9).contains(ChatMetrics.bubblePaddingV))
        #expect(ChatMetrics.bubblePaddingH > ChatMetrics.bubblePaddingV)
        #expect((16...22).contains(ChatMetrics.cornerRadius))
    }

    @Test func bubblesTakeAboutThreeQuartersOfTheRow() {
        #expect((0.7...0.8).contains(ChatMetrics.maxWidthFraction))
    }

    @Test func groupsAreTightAndSendersApart() {
        #expect((2...3).contains(ChatMetrics.intraGroupSpacing))
        #expect((10...12).contains(ChatMetrics.interGroupSpacing))
        #expect(ChatMetrics.intraGroupSpacing < ChatMetrics.interGroupSpacing)
    }

    @Test func bodyIsSeventeenAndCodeIsOnePointSmaller() {
        #expect(ChatMetrics.bodyPointSize == 17)
        #expect(abs(ChatMetrics.codeSizeRatio * ChatMetrics.bodyPointSize - 16) < 0.001)
        #expect(ChatMetrics.lineSpacing >= 0 && ChatMetrics.lineSpacing <= 2)
    }

    @Test func markdownBlocksSitFartherApartThanListItems() {
        #expect(ChatMetrics.listItemSpacing < ChatMetrics.blockSpacing)
        #expect(ChatMetrics.headingSpacingBelow <= ChatMetrics.blockSpacing)
        #expect(ChatMetrics.blockSpacing <= ChatMetrics.interGroupSpacing)
    }
}

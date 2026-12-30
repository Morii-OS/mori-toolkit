// SPDX-FileCopyrightText: 2026 Mori OS
// SPDX-License-Identifier: BSD-3-Clause

// The Mori design tokens, measured rather than asserted by eye.
//
// A palette that looks calm on a calibrated monitor is not necessarily readable:
// what makes a desktop usable is the contrast between the pairs that carry text,
// and the only honest way to keep that is to compute it here on every build. The
// floors are WCAG 2.1 AA: 4.5:1 for text, 3:1 for a non-text interface component
// against what sits behind it.

#include <gtest/gtest.h>

#include "ui/geometry.h"
#include "ui/theme.h"

#include <array>
#include <cmath>

using namespace cutefish::ui;

namespace {

// WCAG 2.1 relative luminance, from the sRGB components Color already holds.
double luminance(Color color)
{
    const double channel[] = { color.r / 255.0, color.g / 255.0, color.b / 255.0 };
    double linear[3];
    for (int i = 0; i < 3; ++i)
        linear[i] = channel[i] <= 0.03928 ? channel[i] / 12.92 : std::pow((channel[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

double contrast(Color a, Color b)
{
    const double la = luminance(a);
    const double lb = luminance(b);
    return (std::max(la, lb) + 0.05) / (std::min(la, lb) + 0.05);
}

struct Pair
{
    const char *fore;
    const char *back;
    Color foreground;
    Color background;
    double floor;
};

// Every combination a person is meant to read, in both themes. A pair is listed
// where it is actually painted: text on the window, on a card and on a control;
// disabled text, which is exempt from AA but is held to 4.5 here anyway so a dim
// label stays legible; and the label of a filled button, which is the accent
// carrying text rather than the accent carrying an icon.
std::array<Pair, 8> textPairs(const Theme &theme)
{
    return {{
        {"text", "background", theme.text, theme.background, 4.5},
        {"text", "secondBackground", theme.text, theme.secondBackground, 4.5},
        {"text", "alternateBackground", theme.text, theme.alternateBackground, 4.5},
        {"disabledText", "background", theme.disabledText, theme.background, 4.5},
        {"disabledText", "secondBackground", theme.disabledText, theme.secondBackground, 4.5},
        {"disabledText", "alternateBackground", theme.disabledText, theme.alternateBackground, 4.5},
        {"highlightedText", "highlight", theme.highlightedText, theme.highlight, 4.5},
        {"highlight", "alternateBackground", theme.highlight, theme.alternateBackground, 3.0},
    }};
}

} // namespace

TEST(MoriTokensTest, LightTextContrastMeetsAA)
{
    for (const Pair &pair : textPairs(Theme::light()))
        EXPECT_GE(contrast(pair.foreground, pair.background), pair.floor)
            << pair.fore << " on " << pair.back;
}

TEST(MoriTokensTest, DarkTextContrastMeetsAA)
{
    for (const Pair &pair : textPairs(Theme::dark()))
        EXPECT_GE(contrast(pair.foreground, pair.background), pair.floor)
            << pair.fore << " on " << pair.back;
}

// The dark theme's accent is the light end of the sage ramp, so the text on it has
// to be the dark end. This is the failure the palette comment describes, and it is
// the one an inherited highlightedText would cause silently.
TEST(MoriTokensTest, DarkAccentCarriesDarkText)
{
    const Theme dark = Theme::dark();
    EXPECT_LT(luminance(dark.highlightedText), luminance(dark.highlight));
    EXPECT_LT(contrast(Color::rgb(0xFFFFFF), dark.highlight), 4.5)
        << "the dark accent is light, so white would be the wrong ink here";
}

// Surfaces have to be tellable apart without a border, and the order matters: the
// card sits above the window, the control above the card.
TEST(MoriTokensTest, SurfaceOrdering)
{
    const Theme light = Theme::light();
    EXPECT_GT(luminance(light.secondBackground), luminance(light.background));
    EXPECT_GT(luminance(light.secondBackground), luminance(light.alternateBackground));
    EXPECT_GT(luminance(light.background), luminance(light.alternateBackground));

    const Theme dark = Theme::dark();
    EXPECT_GT(luminance(dark.secondBackground), luminance(dark.background));
    EXPECT_GT(luminance(dark.alternateBackground), luminance(dark.secondBackground));
}

// The metrics are a scale, not a pile of numbers: each control step has to be
// larger than the last. The window is the outer edge rather than another control,
// so it is held to be at least as round as the roundest one - equal is a valid
// design, strictly larger is not.
TEST(MoriTokensTest, MetricScaleIsMonotonic)
{
    const Theme theme = Theme::light();
    EXPECT_LT(theme.smallSpacing, theme.mediumSpacing);
    EXPECT_LT(theme.mediumSpacing, theme.largeSpacing);
    EXPECT_LT(theme.smallRadius, theme.mediumRadius);
    EXPECT_LT(theme.mediumRadius, theme.bigRadius);
    EXPECT_LT(theme.bigRadius, theme.hugeRadius);
    EXPECT_GE(theme.windowRadius, theme.hugeRadius);
    // A panel is the roundest thing on the desktop: it floats over everything, is
    // wider than a window and has no title bar carrying the curve.
    EXPECT_GE(theme.panelRadius, theme.windowRadius);
    EXPECT_GT(theme.fontPointSize, 6.0);
    EXPECT_LT(theme.fontPointSize, 24.0);
    EXPECT_GT(theme.fontSize(), theme.smallFontSize());
}

// Light and dark are one design, so they hold the same tokens apart from colour.
TEST(MoriTokensTest, LightAndDarkShareMetrics)
{
    const Theme light = Theme::light();
    const Theme dark = Theme::dark();
    EXPECT_EQ(light.smallRadius, dark.smallRadius);
    EXPECT_EQ(light.mediumRadius, dark.mediumRadius);
    EXPECT_EQ(light.bigRadius, dark.bigRadius);
    EXPECT_EQ(light.hugeRadius, dark.hugeRadius);
    EXPECT_EQ(light.windowRadius, dark.windowRadius);
    EXPECT_EQ(light.panelRadius, dark.panelRadius);
    EXPECT_EQ(light.smallSpacing, dark.smallSpacing);
    EXPECT_EQ(light.mediumSpacing, dark.mediumSpacing);
    EXPECT_EQ(light.largeSpacing, dark.largeSpacing);
    EXPECT_EQ(light.fontPointSize, dark.fontPointSize);
    EXPECT_EQ(light.iconTheme, dark.iconTheme);
    EXPECT_NE(light.darkMode, dark.darkMode);
}

// The accent list is the single source of truth for the index the appearance
// setting stores, so index 0 is Mori's own accent and no entry is a duplicate.
TEST(MoriTokensTest, AccentListIsTheCanonicalOrder)
{
    ASSERT_GT(accent::count, 0);
    EXPECT_EQ(accent::all[0].argb(), accent::sage.argb());
    EXPECT_EQ(accent::all[0].argb(), Theme::light().highlight.argb());
    for (int i = 0; i < accent::count; ++i)
        for (int j = i + 1; j < accent::count; ++j)
            EXPECT_NE(accent::all[i].argb(), accent::all[j].argb()) << i << " and " << j;
}

// An accent has to be tellable apart from the surface it sits on, in whichever
// theme is active. 1.5 is the floor the palette was chosen against: it keeps every
// swatch visible against both the window and the card without forcing a dark accent
// out of a light theme.
TEST(MoriTokensTest, EveryAccentIsVisibleOnBothBackgrounds)
{
    for (const Theme &theme : { Theme::light(), Theme::dark() }) {
        for (int i = 0; i < accent::count; ++i) {
            const double onBackground = contrast(accent::all[i], theme.background);
            const double onSurface = contrast(accent::all[i], theme.secondBackground);
            EXPECT_GE(std::min(onBackground, onSurface), 1.5)
                << accent::all[i].argb() << " (index " << i << ", dark=" << theme.darkMode << ")";
        }
    }
}

// The rule accent::readableTextOn implements: whatever accent a person picks, the
// label on a filled control of that colour has to reach AA. This is the test for the
// claim in the header comment, and it fails on an accent list whose light members
// were left with white labels.
TEST(MoriTokensTest, EveryAccentCarriesReadableLabelText)
{
    for (int i = 0; i < accent::count; ++i) {
        const Color on = accent::readableTextOn(accent::all[i]);
        EXPECT_GE(contrast(on, accent::all[i]), 4.5) << "accent index " << i;
        EXPECT_TRUE(on.argb() == Color::rgb(0xFFFFFF).argb() || on.argb() == Color::rgb(0x101010).argb())
            << "accent index " << i << " got an ink outside the two the toolkit defines";
    }
}

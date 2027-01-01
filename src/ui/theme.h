// SPDX-FileCopyrightText: 2026 Reion Wong <reionwong@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include <cstdint>
#include <string>

#include "base/signal.h"
#include "ui/geometry.h"

namespace cutefish::ui {

// The desktop's colours and metrics. Lengths are logical pixels; font sizes are
// kept in points, as the appearance settings store them.
struct Theme
{
    bool darkMode = false;

    Color background;
    Color secondBackground;
    Color alternateBackground;
    Color text;
    Color disabledText;
    Color highlight;
    Color highlightedText;

    // The corner radii. This is the whole scale: a surface takes the radius of its
    // kind, never a number of its own, so a panel in the shell and a card in Mori
    // Settings with the same kind of corner really do have the same corner.
    //
    //   smallRadius   8   artwork inside a card, a scroll bar, a snapped chip,
    //                     the small plates of the workspace overview
    //   mediumRadius 10   a button, a combo box, a toast, a tooltip's bubble
    //   bigRadius    12   a card, a list row, a Control Center tile, a notification
    //   hugeRadius   14   the roundest control a card holds; nothing in the tree
    //                     takes this today, and the scale keeps its place
    //   windowRadius 14   a window, a menu, a dialog, a window-shaped ghost such
    //                     as the snap preview, which is the window it predicts
    //   panelRadius  16   a surface the shell floats over the desktop: the Control
    //                     Center, a status panel, the OSD, the capture toolbar, the
    //                     clipboard picker. Wider than a window, with no title bar
    //                     to carry the curve, so it takes the roundest corner.
    //
    // A look pack may still override a component's radius, and Settings ▸ Menu the
    // bar's; those are deliberate choices, not drift. scripts/check-design-tokens.py
    // fails a build that writes a corner radius somewhere else.
    double smallRadius = 8;
    double mediumRadius = 10;
    double bigRadius = 12;
    double hugeRadius = 14;
    double windowRadius = 14;
    double panelRadius = 16;

    double smallSpacing = 6;
    double mediumSpacing = 9;
    double largeSpacing = 12;

    // Empty: fontconfig's sans-serif.
    std::string fontFamily;
    // The appearance's fixed-pitch family; empty for the platform's default.
    std::string fixedFontFamily;
    double fontPointSize = 9;
    // How heavy ordinary text is: 400, 500, 600 or 700. A label that asks for a
    // weight of its own keeps it; the ones that say nothing are drawn here, so
    // the choice reaches the whole desktop at once. Semibold is what the
    // appearance service starts a session on, and the same number here means a
    // window drawn before that service has answered is not lighter than the same
    // window a frame later.
    int fontWeight = 600;
    std::string iconTheme = "Cutefish";
    // The compositor's window corners on large panels.
    bool continuousCorners = true;
    // The title bar controls as red, yellow and green dots instead of plates.
    bool coloredWindowControls = false;

    // Points to logical pixels at the 96 dpi logical resolution.
    double fontSize() const { return fontPointSize * 4 / 3; }
    double smallFontSize() const { return (fontPointSize - 2) * 4 / 3; }

    static Theme light();
    static Theme dark();

    static const Theme& current();
    // current().iconTheme, on any thread.
    static std::string currentIconTheme();
    // Every window lays out and paints again.
    static void setCurrent(const Theme& theme);
    // Counts the changes, for caches of what the theme decides.
    static uint64_t generation();
    // After setCurrent has reached the windows: for what takes the theme
    // outside them.
    static base::Signal<>& changed();
};

namespace accent {
// Mori's own accents. `sage` is the product accent: the four-petal Mori Bloom in
// muted sage and teal, so it is what a system with no saved choice shows.
// `lavender` and `cream` are the two supporting colours of the identity.
inline constexpr Color sage = Color::rgb(0x1F7A6C);
inline constexpr Color lavender = Color::rgb(0x8C7BD6);
inline constexpr Color cream = Color::rgb(0xF6F4EF);

inline constexpr Color blue = Color::rgb(0x1A76FF);
inline constexpr Color red = Color::rgb(0xFF5C6D);
inline constexpr Color green = Color::rgb(0x35BF56);
inline constexpr Color purple = Color::rgb(0x8266FF);
inline constexpr Color pink = Color::rgb(0xCA64AC);
inline constexpr Color orange = Color::rgb(0xFEA042);
inline constexpr Color grey = Color::rgb(0x4F596B);

// The accent list, in the order of the `Appearance/AccentColor` setting's index.
// This is the only place the order is written: the appearance watcher applies it
// and Mori Settings draws its picker from it, so a choice made in one is the
// choice the other means. Index 0 is Mori's own accent.
inline constexpr Color all[] = {
    sage, blue, red, green, lavender, purple, pink, orange, grey,
};
inline constexpr int count = int(sizeof(all) / sizeof(all[0]));

// The label colour that is readable on a filled accent. WCAG 2.1 AA asks 4.5:1 for
// the text of a pressed button or a selection, and four of the accents a person can
// choose are too light for white: green reaches 2.4:1 and orange 2.0:1. Rather than
// forbid those accents, the toolkit picks whichever of the two ink colours wins, so
// an accent choice never costs a person legible text.
Color readableTextOn(Color background);
} // namespace accent

} // namespace cutefish::ui

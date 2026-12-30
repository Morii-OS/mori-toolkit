// SPDX-FileCopyrightText: 2026 Reion Wong <reionwong@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#include "ui/theme.h"

#include "ui/application.h"
#include "ui/text_context.h"

#include <algorithm>
#include <cmath>
#include <mutex>

namespace cutefish::ui {

static Theme s_current = Theme::light();
static uint64_t s_generation = 0;
static std::mutex s_iconThemeMutex;

// The Mori OS palettes. Every pair that carries text is checked against WCAG 2.1
// AA by tests/theme_token_test.cpp, which measures these values rather than
// trusting the comment; the ratios below are what that test asserts as a floor.
//
// Light: a warm cream ground (the identity's supporting colour) with pine-ink
// text, so the desktop reads as paper rather than as a cool grey.
//   text 12.0:1 on background, 12.8:1 on surface, 10.7:1 on controls
//   disabled text 5.6:1 on background, 4.9:1 on controls
//   white on the sage accent 5.2:1
//
// Dark: an ink ground tinted green rather than neutral, so the sage accent stays
// the same hue in both modes. The accent is the light one here, so the text on it
// is dark: white on #4FB39D is only 2.5:1, which is why highlightedText is not
// simply inherited from the light theme.
Theme Theme::light()
{
    Theme theme;
    theme.darkMode = false;
    theme.background = Color::rgb(0xF6F4EF);
    theme.secondBackground = Color::rgb(0xFCFBF8);
    theme.alternateBackground = Color::rgb(0xEAE7DF);
    theme.text = Color::rgb(0x24332F);
    theme.disabledText = Color::rgb(0x57655F);
    theme.highlight = accent::sage;
    theme.highlightedText = Color::rgb(0xFFFFFF);
    return theme;
}

Theme Theme::dark()
{
    Theme theme;
    theme.darkMode = true;
    theme.background = Color::rgb(0x141817);
    theme.secondBackground = Color::rgb(0x1C211F);
    theme.alternateBackground = Color::rgb(0x262D2A);
    theme.text = Color::rgb(0xEAF0EC);
    theme.disabledText = Color::rgb(0x93A29C);
    theme.highlight = Color::rgb(0x4FB39D);
    theme.highlightedText = Color::rgb(0x101010);
    return theme;
}

// The two inks a label is drawn in, and the WCAG 2.1 ratio between each and the
// colour behind it.
static double contrastRatio(Color a, Color b)
{
    auto luminance = [](Color c) {
        const double channel[] = { c.r / 255.0, c.g / 255.0, c.b / 255.0 };
        double linear = 0;
        const double weight[] = { 0.2126, 0.7152, 0.0722 };
        for (int i = 0; i < 3; ++i) {
            const double v = channel[i] <= 0.03928 ? channel[i] / 12.92
                                                   : std::pow((channel[i] + 0.055) / 1.055, 2.4);
            linear += weight[i] * v;
        }
        return linear;
    };
    const double la = luminance(a);
    const double lb = luminance(b);
    return (std::max(la, lb) + 0.05) / (std::min(la, lb) + 0.05);
}

Color accent::readableTextOn(Color background)
{
    static constexpr Color white = Color::rgb(0xFFFFFF);
    static constexpr Color ink = Color::rgb(0x101010);
    return contrastRatio(white, background) >= contrastRatio(ink, background) ? white : ink;
}

const Theme& Theme::current()
{
    return s_current;
}

std::string Theme::currentIconTheme()
{
    const std::lock_guard lock(s_iconThemeMutex);
    return s_current.iconTheme;
}

void Theme::setCurrent(const Theme& theme)
{
    // A heavier weight is a different face, so the cached typefaces and the
    // measured widths of every label go with it.
    const bool fontChanged = theme.fontFamily != s_current.fontFamily
            || theme.fontWeight != s_current.fontWeight;
    {
        const std::lock_guard lock(s_iconThemeMutex);
        s_current = theme;
    }
    if (Application* application = Application::instance(); application && fontChanged)
        application->fontsChanged();
    ++s_generation;
    if (Application* application = Application::instance())
        application->themeChanged();
    changed().emit();
}

uint64_t Theme::generation()
{
    return s_generation;
}

base::Signal<>& Theme::changed()
{
    static base::Signal<> signal;
    return signal;
}

} // namespace cutefish::ui

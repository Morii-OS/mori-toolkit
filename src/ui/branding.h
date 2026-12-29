// SPDX-FileCopyrightText: 2026 Mori OS <devel@mori-os.dev>
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#include <string>

namespace cutefish::ui::branding {

// The Mori Bloom, in the three drawings the desktop actually needs.
//
// Tone     keeps each petal's measured fold. Use it where the mark is large enough
//          to show it: the boot splash, the login screen, the About page, the
//          launcher's own tile.
// Symbolic one ink weight per diagonal pair, with the gutter opened to the width
//          measured to keep four separate petals from 22 px up. This is the mark the
//          menu bar, the panels and the toolbars draw.
// Micro    the same, opened further so the four petals still separate at 16 px.
enum class Variant { Tone, Symbolic, Micro };

// The single place the desktop decides which branding file to draw. Every surface
// that carries the Bloom asks here, so a theme change reaches all of them at once
// and no component keeps its own copy of the choice.
//
// darkGround is true when the mark sits on a dark field, which is the inverse of the
// theme's own name: a dark theme puts the mark on dark ground and so needs light ink.
// Resolves to an installed path, or the empty string when no branding is installed.
// A surface that gets an empty string draws nothing rather than a placeholder: the
// mark is either Mori's or it is absent.
std::string markFile(bool darkGround, Variant variant = Variant::Symbolic);

// The directory the masters are installed in, or the empty string when there is
// none. Resolved on every call, so a component started before $MORI_BRAND_DIR was
// in place picks it up as soon as it is. Useful for a surface that needs the whole
// directory - an icon theme, a desktop entry - rather than one file.
std::string markDirectory();

} // namespace cutefish::ui::branding

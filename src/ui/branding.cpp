// SPDX-FileCopyrightText: 2026 Mori OS <devel@mori-os.dev>
// SPDX-License-Identifier: BSD-3-Clause

#include "ui/branding.h"

#include <cstdlib>
#include <string>
#include <vector>

#include <sys/stat.h>

#ifndef MORI_BRAND_INSTALL_DIR
#define MORI_BRAND_INSTALL_DIR "/usr/share/mori/brand"
#endif

namespace cutefish::ui::branding {
namespace {

// The file name each drawing is installed under. The stem is the same one the
// masters are generated with, so an installed file and a master differ only by the
// directory they live in.
const char* stem(Variant variant)
{
    switch (variant) {
    case Variant::Tone:
        return "mori-bloom";
    case Variant::Micro:
        return "mori-bloom-micro";
    case Variant::Symbolic:
        break;
    }
    return "mori-bloom-symbolic";
}

// Where the masters are looked for, in order. The override exists so a developer
// running the compositor out of a build tree, or a test, can point the desktop at a
// generated set without installing anything.
std::vector<std::string> candidates()
{
    std::vector<std::string> out;
    if (const char* env = std::getenv("MORI_BRAND_DIR")) {
        if (*env)
            out.push_back(env);
    }
    out.push_back(MORI_BRAND_INSTALL_DIR);
    out.push_back("/usr/local/share/mori/brand");
    out.push_back("/usr/share/mori/brand");
    return out;
}

bool isFile(const std::string& path)
{
    struct stat st;
    return !path.empty() && ::stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

} // namespace

std::string markDirectory()
{
    // Nothing is cached. The set is four stat calls, which is cheap, and a component
    // that resolved the directory before $MORI_BRAND_DIR was in place would otherwise
    // hold onto the wrong answer for the rest of its life.
    for (const std::string& candidate : candidates()) {
        if (isFile(candidate + "/mori-bloom-symbolic-dark.svg"))
            return candidate;
    }
    return {};
}

std::string markFile(bool darkGround, Variant variant)
{
    const std::string dir = markDirectory();
    if (dir.empty())
        return {};
    // The masters are named for the ink they carry: light ink for a dark ground.
    const std::string path = dir + '/' + stem(variant) + (darkGround ? "-dark.svg" : "-light.svg");
    return isFile(path) ? path : std::string();
}

} // namespace cutefish::ui::branding

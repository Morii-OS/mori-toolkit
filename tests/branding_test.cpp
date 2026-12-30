// SPDX-FileCopyrightText: 2026 Mori OS <devel@mori-os.dev>
// SPDX-License-Identifier: BSD-3-Clause

#include "ui/branding.h"

#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include <stdlib.h>
#include <unistd.h>

#include <gtest/gtest.h>

namespace branding = cutefish::ui::branding;

namespace {

// The eleven files generate-identity.py writes. The set is listed rather than walked
// because a master that stops being installed is a silent regression: every surface
// draws whatever the resolver finds, so a missing pair only shows up as the wrong ink
// on the wrong ground, on one theme, some of the time.
const std::vector<std::string> kMasters = {
        "mori-bloom.svg",
        "mori-bloom-dark.svg",
        "mori-bloom-light.svg",
        "mori-bloom-symbolic.svg",
        "mori-bloom-symbolic-dark.svg",
        "mori-bloom-symbolic-light.svg",
        "mori-bloom-micro.svg",
        "mori-bloom-micro-dark.svg",
        "mori-bloom-micro-light.svg",
        "geometry.json",
        "tone.json",
};

bool under(const std::string& dir, const std::string& path)
{
    return path.size() > dir.size() + 1 && path.compare(0, dir.size(), dir) == 0
            && path[dir.size()] == '/';
}

std::string readFile(const std::string& path)
{
    std::ifstream in(path);
    std::ostringstream body;
    body << in.rdbuf();
    return body.str();
}

// The x of a master's first path command, which is where its left-hand petals start.
std::string firstPathNumber(const std::string& svg)
{
    const size_t m = svg.find("d=\"M");
    if (m == std::string::npos)
        return {};
    // The literal is four characters, so the number starts one past it.
    const size_t start = m + 4;
    const size_t comma = svg.find(',', start);
    return comma == std::string::npos ? std::string() : svg.substr(start, comma - start);
}

// A directory of masters that $MORI_BRAND_DIR can be pointed at.
class BrandDirectory : public testing::Test
{
protected:
    void SetUp() override
    {
        char tmpl[] = "/tmp/mori-brand-XXXXXX";
        const char* dir = ::mkdtemp(tmpl);
        ASSERT_NE(dir, nullptr);
        m_dir = dir;
        if (const char* saved = ::getenv("MORI_BRAND_DIR"))
            m_saved = saved;
    }

    void TearDown() override
    {
        for (const std::string& file : m_written)
            ::remove(file.c_str());
        ::rmdir(m_dir.c_str());
        if (m_saved.empty())
            ::unsetenv("MORI_BRAND_DIR");
        else
            ::setenv("MORI_BRAND_DIR", m_saved.c_str(), 1);
    }

    void write(const std::string& name)
    {
        const std::string path = m_dir + '/' + name;
        std::ofstream out(path);
        out << readFile(std::string(MORI_BRAND_SOURCE_DIR) + '/' + name);
        m_written.push_back(path);
    }

    void useAsBrandDir() { ::setenv("MORI_BRAND_DIR", m_dir.c_str(), 1); }
    const std::string& dir() const { return m_dir; }

private:
    std::string m_dir;
    std::string m_saved;
    std::vector<std::string> m_written;
};

} // namespace

TEST_F(BrandDirectory, ResolvesEachVariantForTheGroundItSitsOn)
{
    for (const std::string& master : kMasters)
        write(master);
    useAsBrandDir();

    EXPECT_EQ(branding::markFile(true, branding::Variant::Tone), dir() + "/mori-bloom-dark.svg");
    EXPECT_EQ(branding::markFile(false, branding::Variant::Tone), dir() + "/mori-bloom-light.svg");
    EXPECT_EQ(branding::markFile(true, branding::Variant::Symbolic),
              dir() + "/mori-bloom-symbolic-dark.svg");
    EXPECT_EQ(branding::markFile(false, branding::Variant::Symbolic),
              dir() + "/mori-bloom-symbolic-light.svg");
    EXPECT_EQ(branding::markFile(true, branding::Variant::Micro),
              dir() + "/mori-bloom-micro-dark.svg");
    EXPECT_EQ(branding::markFile(false, branding::Variant::Micro),
              dir() + "/mori-bloom-micro-light.svg");
    EXPECT_EQ(branding::markDirectory(), dir());
}

TEST_F(BrandDirectory, SymbolicIsWhatACallSiteThatAsksForNothingGets)
{
    for (const std::string& master : kMasters)
        write(master);
    useAsBrandDir();

    // The menu bar, the panels and the toolbars all take the symbolic mark and there
    // are many call sites, so a default that flipped would move all of them at once.
    EXPECT_EQ(branding::markFile(true), dir() + "/mori-bloom-symbolic-dark.svg");
    EXPECT_EQ(branding::markFile(true), branding::markFile(true, branding::Variant::Symbolic));
}

TEST_F(BrandDirectory, APartialDirectoryIsNeverUsedForTheFileItLacks)
{
    // The set is keyed on the file every surface asks for first. A directory holding
    // the tone masters but no symbolic pair is not a brand directory, and must not be
    // half-trusted: the resolver either answers from it completely or not at all.
    write("mori-bloom-dark.svg");
    write("mori-bloom-light.svg");
    useAsBrandDir();

    EXPECT_FALSE(under(dir(), branding::markDirectory()));
    EXPECT_FALSE(under(dir(), branding::markFile(true)));
    EXPECT_FALSE(under(dir(), branding::markFile(false)));
}

TEST_F(BrandDirectory, ADirectoryMissingOneInkNeverAnswersWithTheOther)
{
    // Only dark ink is present. A caller on a light ground must get nothing rather
    // than white ink laid on a white bar: an absent mark is a better failure than an
    // invisible one, and the surface is told to draw nothing when the answer is empty.
    for (const std::string& master : kMasters)
        write(master);
    ::remove((dir() + "/mori-bloom-symbolic-light.svg").c_str());
    useAsBrandDir();

    ASSERT_EQ(branding::markDirectory(), dir());
    EXPECT_EQ(branding::markFile(true), dir() + "/mori-bloom-symbolic-dark.svg");
    EXPECT_TRUE(branding::markFile(false).empty());
}

TEST_F(BrandDirectory, AnEmptyOverrideIsNoDirectoryAtAll)
{
    for (const std::string& master : kMasters)
        write(master);
    const std::string mine = dir();
    ::setenv("MORI_BRAND_DIR", "", 1);

    // An empty $MORI_BRAND_DIR must not become the current directory or the root.
    const std::string dir = branding::markDirectory();
    EXPECT_TRUE(dir.empty() || dir.front() == '/') << dir;
    EXPECT_NE(dir, mine);
}

TEST(CommittedBrandingAssets, EveryInstalledMasterIsPresent)
{
    const std::string dir = MORI_BRAND_SOURCE_DIR;
    for (const std::string& master : kMasters)
        EXPECT_FALSE(readFile(dir + '/' + master).empty()) << dir << '/' << master;
}

TEST(CommittedBrandingAssets, EachInkVariantCarriesTheInkItsNamePromises)
{
    const std::string dir = MORI_BRAND_SOURCE_DIR;
    for (const char* stem : {"mori-bloom", "mori-bloom-symbolic", "mori-bloom-micro"}) {
        const std::string dark = readFile(dir + '/' + stem + "-dark.svg");
        const std::string light = readFile(dir + '/' + stem + "-light.svg");
        ASSERT_FALSE(dark.empty()) << stem;
        ASSERT_FALSE(light.empty()) << stem;
        // Light ink for a dark ground, dark ink for a light ground. The pairing is the
        // whole reason the masters come in three; a build that swapped the suffixes
        // would pass every other check and put white on white in dark mode.
        EXPECT_NE(dark.find("fill=\"#FFFFFF\""), std::string::npos) << stem;
        EXPECT_NE(light.find("fill=\"#000000\""), std::string::npos) << stem;
        EXPECT_EQ(dark.find("fill=\"#000000\""), std::string::npos) << stem;
        EXPECT_NE(dark.find("viewBox=\"0 0 1000 1000\""), std::string::npos) << stem;
    }
    // The unthemed master takes its colour from whoever draws it.
    EXPECT_NE(readFile(dir + "/mori-bloom.svg").find("fill=\"currentColor\""), std::string::npos);
}

// Every <stop> in a tone master paints the mark. SVG's default stop colour is black and
// a gradient replaces the fill of the path it is applied to rather than shading the group
// around it, so a fold whose stops carry only stop-opacity rasterises as a black bloom no
// matter what the group says. That is how the boot splash lost its mark on a black field:
// the group check above passed, -dark and -light came out pixel-for-pixel the same, and
// nothing until a screenshot noticed.
TEST(CommittedBrandingAssets, AFoldStopThatNamesNoColourWouldPaintTheMarkBlack)
{
    const std::string dir = MORI_BRAND_SOURCE_DIR;
    const auto stopTags = [](const std::string& svg) {
        std::vector<std::string> tags;
        for (size_t at = svg.find("<stop"); at != std::string::npos; at = svg.find("<stop", at + 1))
            tags.push_back(svg.substr(at, svg.find('>', at) - at));
        return tags;
    };
    const auto unpainted = [&dir, &stopTags](const std::string& name, const std::string& ink) {
        int missing = 0;
        for (const std::string& tag : stopTags(readFile(dir + '/' + name)))
            if (tag.find("stop-color=\"" + ink + "\"") == std::string::npos)
                ++missing;
        return missing;
    };

    // The tone master is the measured fold, so it has stops to check at all.
    EXPECT_FALSE(stopTags(readFile(dir + "/mori-bloom-dark.svg")).empty());
    EXPECT_EQ(unpainted("mori-bloom-dark.svg", "#FFFFFF"), 0);
    EXPECT_EQ(unpainted("mori-bloom-light.svg", "#000000"), 0);
    // The unthemed master has to follow the caller's colour in the fold too, or a mark
    // drawn with `color: white` arrives as white petals around a black fold.
    EXPECT_EQ(unpainted("mori-bloom.svg", "currentColor"), 0);

    // The flattened families carry no fold at panel size, so there is nothing there to
    // get wrong; a gradient appearing in one of them is a change of design, not a fix.
    for (const char* stem : {"mori-bloom-symbolic", "mori-bloom-micro"}) {
        for (const char* ground : {"-dark", "-light"}) {
            const std::string name = std::string(stem) + ground + ".svg";
            ASSERT_FALSE(readFile(dir + '/' + name).empty()) << name;
            EXPECT_TRUE(stopTags(readFile(dir + '/' + name)).empty()) << name;
        }
    }
}

TEST(CommittedBrandingAssets, ThePetalShapeIsCommonAndOnlyTheGutterMoves)
{
    const std::string dir = MORI_BRAND_SOURCE_DIR;
    const std::string tone = readFile(dir + "/mori-bloom-dark.svg");
    const std::string symbolic = readFile(dir + "/mori-bloom-symbolic-dark.svg");
    const std::string micro = readFile(dir + "/mori-bloom-micro-dark.svg");
    ASSERT_FALSE(tone.empty());
    ASSERT_FALSE(symbolic.empty());
    ASSERT_FALSE(micro.empty());

    // The straight run along a petal's top edge, read off its path: 91.07 -> 305.21 in
    // the tone master. It is the petal's width less the two corner radii, so it moves
    // if the shape moves and stays put when only the gutter does.
    const auto topRun = [&dir](const std::string& name) {
        const std::string svg = readFile(dir + '/' + name);
        const std::string first = firstPathNumber(svg);
        const size_t a = svg.find('L', svg.find("d=\"M"));
        const size_t comma = svg.find(',', a);
        return std::stod(svg.substr(a + 1, comma - a - 1)) - std::stod(first);
    };
    EXPECT_NEAR(topRun("mori-bloom-dark.svg"), topRun("mori-bloom-symbolic-dark.svg"), 0.02);
    EXPECT_NEAR(topRun("mori-bloom-dark.svg"), topRun("mori-bloom-micro-dark.svg"), 0.02);

    // Wider gutters push the left petals further out, so the first number falls.
    EXPECT_LT(std::stod(firstPathNumber(micro)), std::stod(firstPathNumber(symbolic)));
    EXPECT_LT(std::stod(firstPathNumber(symbolic)), std::stod(firstPathNumber(tone)));
}

TEST(CommittedBrandingAssets, TheGeometryAndToneRecordsAreReadable)
{
    const std::string dir = MORI_BRAND_SOURCE_DIR;
    const std::string geometry = readFile(dir + "/geometry.json");
    const std::string tone = readFile(dir + "/tone.json");
    for (const char* key : {"\"petalW\"", "\"petalH\"", "\"gutterX\"", "\"gutterY\"",
                            "\"sideRadius\"", "\"innerRadius\"", "\"symbolicGutterScale\"",
                            "\"microGutterScale\""})
        EXPECT_NE(geometry.find(key), std::string::npos) << key;
    for (const char* key : {"A-dark", "B-dark", "A-light", "B-light"})
        EXPECT_NE(tone.find(key), std::string::npos) << key;
}

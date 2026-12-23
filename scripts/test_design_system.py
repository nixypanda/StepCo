"""Source-level guards for the family scales (co-design/design-spec.md)."""

from __future__ import annotations

import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DESIGN_DIRS = ("StepCo", "StepCoWidget", "StepCoWatchWidget")

STRING_RE = re.compile(r'"(?:\\.|[^"\\\n])*"')
BLOCK_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)
LINE_COMMENT_RE = re.compile(r"//[^\n]*")

GEOMETRY_ARGUMENT_RE = re.compile(
    r"\b(?:\w*[sS]pacing|\w*[pP]adding|\w*[cC]ornerRadius|cornerSize"
    r"|(?:top|bottom)(?:Leading|Trailing)Radius|gap|minLength)\s*(?::|=(?!=))"
)
DECLARATION_RE = re.compile(r"\b(?:let|var)\s+$")
RADIUS_RE = re.compile(
    r"\b(?P<declaration>(?:let|var)\s+)?(?P<name>\w*[rR]adius)\b"
    r"(?:(?:\s*:\s*\w+)?\s*=(?!=)|\s*:\s*\w+\s*(?=\{))"
)
NAMED_RADII = {"barRadius", "lineRadius", "ringRadius", "faceRadius"}
PROPORTION_RE = re.compile(
    r"(?<![\w.])(?!Spacing\b|CornerRadius\b|[\d.])[\w.]*[\w)]\s*(?:/\s*[\d.]+|\*\s*0?\.\d+)"
    r"(?![\w.])|\)\s*(?:/\s*[\d.]+|\*\s*0?\.\d+)(?![\w.])"
    r"|(?<![\w.])0?\.\d+\s*\*\s*(?!Spacing\b|CornerRadius\b)[A-Za-z_(]"
)
GEOMETRY_CALL_RE = re.compile(
    r"(?:\.(?:padding|safeAreaPadding|contentMargins|listRowSpacing|listRowInsets"
    r"|listSectionSpacing|lineSpacing|offset|cornerRadius)|\bEdgeInsets)\s*\("
)
BARE_STACK_RE = re.compile(
    r"\b(?:Lazy)?[HV]Stack\s*(?:\((?![^()]*\bspacing\s*:)[^()]*\)\s*)?\{"
)
# Zero is allowed: it means "no gap", not a step on the scale.
NONZERO_NUMBER_RE = re.compile(r"(?<![\w.])(?=[\d.]*[1-9])\d[\d.]*")
ANIMATION_CALL_RE = re.compile(
    r"(?:\.(?:linear|ease(?:In|Out|InOut)|(?:interactive|interpolating)?[sS]pring"
    r"|snappy|smooth|bouncy|timingCurve)|\bUIView\.(?:animate|transition)"
    r"|\bUIViewPropertyAnimator)\s*\("
)
DURATION_ARGUMENT_RE = re.compile(r"\b(?:duration|withDuration|response)\s*:")
FONT_SIZE_RE = re.compile(r"\.system\(\s*size\s*:|\bsystemFont\(\s*ofSize\s*:")
CUSTOM_FONT_RE = re.compile(r"\.custom\(")
TERNARY_RE = re.compile(r"\s+\?\s")
CONDITION_RE = re.compile(r"\b(?:if|guard|while|switch)\b[^{}]*\{|\bcase\b[^:{}]*:")
SPEC_TOKENS = {
    "Spacing": {"xxs": 2, "xs": 4, "s": 8, "m": 12, "l": 16, "xl": 20, "xxl": 24},
    "CornerRadius": {
        "small": 8,
        "control": 12,
        "card": 16,
        "plateSmall": 20,
        "plateLarge": 28,
        "pill": 999,
    },
    "Motion": {
        "color": 0.16,
        "standard": 0.18,
        "surface": 0.22,
        "progress": 0.25,
        "shimmer": 1.2,
    },
}


def argument_end(source: str, start: int, stop_at_comma: bool) -> int:
    depth = 0
    for index in range(start, len(source)):
        character = source[index]
        if character in "([{":
            depth += 1
        elif character in ")]}":
            if depth == 0:
                return index
            depth -= 1
        elif character == "," and depth == 0 and stop_at_comma:
            return index
    return len(source)


def declaration_end(source: str, start: int, limit: int) -> int:
    line_end = source.find("\n", start)
    if line_end == -1:
        return limit
    body = source.find("{", start, line_end)
    if body == -1:
        return min(limit, line_end)
    return argument_end(source, body + 1, stop_at_comma=False)


def without_conditions(source: str) -> str:
    """Blank what only chooses between values, so its numbers do not count."""
    spans = [match.span() for match in CONDITION_RE.finditer(source)]
    for question in TERNARY_RE.finditer(source):
        depth = 0
        start = question.start()
        while start > 0:
            character = source[start - 1]
            if character in ")]}":
                depth += 1
            elif character in "([{":
                if depth == 0:
                    break
                depth -= 1
            elif character in ",:\n" and depth == 0:
                break
            start -= 1
        spans.append((start, question.start()))
    for start, end in spans:
        source = source[:start] + " " * (end - start) + source[end:]
    return source


def has_raw_number(source: str, start: int, end: int) -> bool:
    return bool(NONZERO_NUMBER_RE.search(without_conditions(source[start:end])))


def has_raw_length(source: str, start: int, end: int) -> bool:
    """A share of a calculated size, such as `height / 2`, is not a raw length."""
    shares = PROPORTION_RE.sub(
        lambda match: re.sub(r"(?<![\w.])[\d.]+", " ", match.group()),
        source[start:end],
    )
    return has_raw_number(shares, 0, len(shares))


def raw_radii(source: str) -> list[re.Match[str]]:
    failures = []
    for match in RADIUS_RE.finditer(source):
        if match["name"] in NAMED_RADII:
            continue
        end = argument_end(source, match.end(), stop_at_comma=True)
        if match["declaration"]:
            end = declaration_end(source, match.end(), end)
        if has_raw_length(source, match.end(), end):
            failures.append(match)
    return failures


def raw_geometry(source: str) -> list[re.Match[str]]:
    failures = list(BARE_STACK_RE.finditer(source)) + raw_radii(source)
    for pattern, stop_at_comma in (
        (GEOMETRY_ARGUMENT_RE, True),
        (GEOMETRY_CALL_RE, False),
    ):
        for match in pattern.finditer(source):
            end = argument_end(source, match.end(), stop_at_comma)
            if match.group().endswith("=") or DECLARATION_RE.search(
                source, 0, match.start()
            ):
                end = declaration_end(source, match.end(), end)
            if has_raw_length(source, match.end(), end):
                failures.append(match)
    return failures


def raw_durations(source: str) -> list[re.Match[str]]:
    failures = []
    for call in ANIMATION_CALL_RE.finditer(source):
        call_end = argument_end(source, call.end(), stop_at_comma=False)
        for match in DURATION_ARGUMENT_RE.finditer(source, call.end(), call_end):
            end = argument_end(source, match.end(), stop_at_comma=True)
            if has_raw_number(source, match.end(), end):
                failures.append(match)
    return failures


def raw_fonts(source: str) -> list[re.Match[str]]:
    return list(CUSTOM_FONT_RE.finditer(source)) + [
        match
        for match in FONT_SIZE_RE.finditer(source)
        if has_raw_number(
            source, match.end(), argument_end(source, match.end(), stop_at_comma=True)
        )
    ]


def declared_tokens(source: str) -> dict[str, dict[str, str]]:
    return {
        name: {
            token: value.strip()
            for token, value in re.findall(
                r"static let (\w+)[^=]*=(.*?)(?=\bstatic\b|\Z)", body, re.DOTALL
            )
        }
        for name, body in re.findall(r"enum (\w+)[^{]*\{([^}]*)\}", source)
    }


def swift_files(directory: str) -> list[str]:
    found: list[str] = []
    if not os.path.isdir(directory):
        return found
    for root, _, files in os.walk(directory):
        found.extend(
            os.path.join(root, name) for name in files if name.endswith(".swift")
        )
    return sorted(found)


def design_sources() -> list[tuple[str, str]]:
    return [
        (path, source_code(path))
        for name in DESIGN_DIRS
        for path in swift_files(os.path.join(ROOT, name))
    ]


def source_code(path: str) -> str:
    with open(path, encoding="utf-8") as handle:
        source = handle.read()
    # Mask string contents before comment removal, so URL slashes aren't comments.
    source = STRING_RE.sub(lambda match: " " * len(match.group()), source)
    source = BLOCK_COMMENT_RE.sub(
        lambda match: "\n" * match.group().count("\n"), source
    )
    return LINE_COMMENT_RE.sub("", source)


def location(path: str, source: str, match: re.Match[str], token: str) -> str:
    line = source.count("\n", 0, match.start()) + 1
    return f"{os.path.relpath(path, ROOT)}:{line}: {token}"


class DesignSystemTests(unittest.TestCase):
    def test_layout_uses_geometry_tokens(self):
        failures = [
            location(path, source, match, match.group())
            for path, source in design_sources()
            for match in raw_geometry(source)
        ]
        self.assertEqual(
            failures,
            [],
            "use Spacing/CornerRadius from StepCo/Presentation/Geometry.swift:\n"
            + "\n".join(failures),
        )

    def test_animations_use_motion_tokens(self):
        failures = [
            location(path, source, match, match.group())
            for path, source in design_sources()
            for match in raw_durations(source)
        ]
        self.assertEqual(
            failures,
            [],
            "use Motion or a named constant beside the animation:\n"
            + "\n".join(failures),
        )

    def test_fonts_use_named_sizes(self):
        failures = [
            location(path, source, match, match.group())
            for path, source in design_sources()
            for match in raw_fonts(source)
        ]
        self.assertEqual(
            failures,
            [],
            "use a text style, a numeral or a named size beside the component:\n"
            + "\n".join(failures),
        )

    def test_tokens_have_the_family_values(self):
        for file, names in (
            ("Geometry.swift", ("Spacing", "CornerRadius")),
            ("Motion.swift", ("Motion",)),
        ):
            declared = declared_tokens(
                source_code(os.path.join(ROOT, "StepCo", "Presentation", file))
            )
            for name in names:
                self.assertTrue(declared[name], name)
                for token, value in declared[name].items():
                    self.assertEqual(
                        value, str(SPEC_TOKENS[name].get(token)), f"{name}.{token}"
                    )

    def test_token_values_are_read_whole(self):
        self.assertEqual(
            declared_tokens(
                "enum Spacing {\n"
                "    static let xs: CGFloat = 4\n"
                "    static let s: CGFloat = 8 + 2\n"
                "    static let m: CGFloat = 12\n        * 2\n"
                "}"
            ),
            {"Spacing": {"xs": "4", "s": "8 + 2", "m": "12\n        * 2"}},
        )

    def test_design_scan_covers_app_widgets_and_watch(self):
        scanned = {os.path.relpath(path, ROOT) for path, _ in design_sources()}
        for expected in (
            "StepCo/App/DashboardView.swift",
            "StepCo/WatchApp/WatchDashboardView.swift",
            "StepCoWidget/StepCoWidget.swift",
            "StepCoWatchWidget/StepCoWatchWidget.swift",
        ):
            self.assertIn(expected, scanned)

    def test_motion_scanner_separates_raw_durations_from_tokens(self):
        for raw in (
            "withAnimation(.easeOut(duration: 0.2)) {",
            ".animation(reduceMotion ? nil : .linear(duration: 1), value: x)",
            ".spring(response: 0.28, dampingFraction: Settle.damping)",
            "UIView.animate(withDuration: 0.3) {",
            "UIView.transition(with: view, duration: 0.3, options: []) {",
        ):
            self.assertTrue(raw_durations(raw), raw)
        for allowed in (
            ".easeInOut(duration: Motion.standard)",
            ".spring(response: Settle.settleResponse, dampingFraction: 0.9)",
            "breathe(time, duration: 4.5)",
            ".easeOut(duration: count > 3 ? Motion.standard : Motion.progress)",
            "UIView.animate(withDuration: Motion.standard) {",
        ):
            self.assertEqual(raw_durations(allowed), [], allowed)

    def test_font_scanner_separates_raw_sizes_from_names(self):
        for raw in (
            ".font(.system(size: 13))",
            ".font(.system(size: 12.5 * unit, weight: .bold))",
            ".font(.system(size: min(countdownSize, 96), design: .rounded))",
            ".font(.custom(name, size: size))",
            "UIFont.systemFont(ofSize: 15)",
        ):
            self.assertTrue(raw_fonts(raw), raw)
        for allowed in (
            ".font(.system(size: countdownSize, weight: .bold))",
            ".font(.system(size: Self.headlineSize * unit))",
            ".font(.system(.body, design: .rounded))",
            ".font(.headline)",
        ):
            self.assertEqual(raw_fonts(allowed), [], allowed)

    def test_geometry_scanner_separates_raw_values_from_tokens(self):
        for raw in (
            "VStack(spacing: 8) {",
            "Grid(horizontalSpacing: 12, verticalSpacing: 0) {",
            "Spacer(minLength: 0.5)",
            "RoundedRectangle(cornerRadius: 16, style: .continuous)",
            ".padding(10)",
            ".padding(.horizontal, -6)",
            ".padding([.top, .leading], 4)",
            "EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 0)",
            "EdgeInsets(top: 0.5, leading: 0, bottom: 0, trailing: 0)",
            "HStack(spacing: compact ? 10 : Spacing.s) {",
            ".padding(.top, Spacing.s + 2)",
            ".padding(.init(top: 10, leading: 0, bottom: 0, trailing: 0))",
            ".contentMargins(.top, 10, for: .scrollContent)",
            ".listRowSpacing(10)",
            ".cornerRadius(10)",
            "VStack(alignment: .leading) {",
            "VStack {",
            "static let rowSpacing: CGFloat = 4",
            "let gap: CGFloat = 3",
            "var cornerRadius: CGFloat {\n    isThumb ? 12 : 28\n}",
            "PinnedActionBar(verticalPadding: 10) {",
            ".padding(14 * unit)",
            "HStack {",
            "HStack(alignment: .firstTextBaseline) {",
            "LazyVStack(alignment: .leading, pinnedViews: .sectionHeaders) {",
            "LazyHStack {",
            "UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 0)",
            ".clipShape(.rect(topLeadingRadius: Spacing.s, topTrailingRadius: 10))",
            "RoundedRectangle(cornerSize: CGSize(width: 10, height: 10))",
            ".listRowInsets(.init(top: 6, leading: 0, bottom: 6, trailing: 0))",
            ".offset(y: -6)",
            ".lineSpacing(3)",
            ".offset(y: 10)",
            ".offset(y: height / 2 - 6)",
            ".offset(y: 10 / 2)",
            ".padding(Spacing.m * 0.5)",
            ".padding(Spacing.m / 2)",
            "let radius = size >= 120 ? 30 : 18",
            "var thumbRadius: CGFloat = 10",
            "var radius: CGFloat { isThumb ? 10 : 30 }",
            "func plate(radius: CGFloat = 10, size: CGFloat) {",
            "layer.cornerRadius = 10",
            "HStack(spacing: count > 3 ? 10 : Spacing.s) {",
            "var gap: CGFloat {\n    if count > 3 { return 5 }\n    return Spacing.s\n}",
        ):
            self.assertTrue(raw_geometry(raw), raw)
        for allowed in (
            "VStack(spacing: 0) {",
            "VStack(spacing: Spacing.s) {",
            "Spacer(minLength: 0)",
            ".padding()",
            ".padding(.horizontal)",
            ".padding(.horizontal, -Spacing.s)",
            "RoundedRectangle(cornerRadius: radius)",
            "EdgeInsets(top: 0, leading: Spacing.m, bottom: 0, trailing: 0)",
            "var cornerRadius: CGFloat\nfunc path(in rect: CGRect) { rect.width / 2 }",
            "HStack(alignment: .top, spacing: Spacing.s) {",
            "LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {",
            "UnevenRoundedRectangle(topLeadingRadius: CornerRadius.card)",
            ".offset(x: pagerOffset)",
            ".offset(y: height / 2)",
            ".offset(y: -(rect.height + inset) / 2)",
            ".offset(x: width * 0.5)",
            ".offset(x: 0.5 * width)",
            "let radius = size >= 120 ? CornerRadius.plateLarge : CornerRadius.plateSmall",
            "let radius = min(size.width, size.height) / 2 - lineWidth / 2",
            "func plate(radius: CGFloat = CornerRadius.small, size: CGFloat = 40) {",
            "private static let barRadius: CGFloat = 4",
            ".shadow(radius: 3)",
            "layer.cornerRadius = CornerRadius.card",
            "HStack(spacing: count > 3 ? Spacing.m : Spacing.s) {",
            ".padding(.top, max(width, 3) > 600 ? Spacing.m : 0)",
            "var gap: CGFloat {\n    if count > 3 { return Spacing.m }\n    return Spacing.s\n}",
            "var gap: CGFloat {\n    switch count {\n    case 1: Spacing.s\n    default: 0\n    }\n}",
        ):
            self.assertEqual(raw_geometry(allowed), [], allowed)


if __name__ == "__main__":
    unittest.main()

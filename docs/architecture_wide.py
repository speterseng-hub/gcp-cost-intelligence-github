import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, FancyArrowPatch
from matplotlib import font_manager

# Inter if available
for f in font_manager.findSystemFonts():
    if "Inter-Regular" in f or "Inter-Medium" in f or "Inter-SemiBold" in f:
        font_manager.fontManager.addfont(f)
plt.rcParams["font.family"] = "Inter"

INK = "#1F1F1D"
GREY = "#5F5E5A"
MUTED = "#898781"
BORDER = "#E1E0D9"
BLUE = "#2A78D6"
BLUE_BG = "#E6F1FB"
BLUE_INK = "#0C447C"
PAGE = "#F6F5F2"

W, H = 20, 4.75
fig, ax = plt.subplots(figsize=(W, H), dpi=150)
fig.patch.set_facecolor("white")
ax.set_xlim(0, W)
ax.set_ylim(0, H)
ax.axis("off")

stages = [
    ("Source", "GCP Cloud Billing", [
        "BigQuery export",
        "One row per line item",
        "CLP amounts, UTC times",
    ]),
    ("SQL · BigQuery", "Staging view", [
        "Pacific Time dates",
        "Credits split by type",
        "11 units → 6 families",
        "USD at GCP daily rate",
    ]),
    ("SQL · BigQuery", "Star schema", [
        "Fact: daily cost",
        "Dim SKU: unit family",
        "Dim project",
        "6 validation queries",
    ]),
    ("Power Query", "Import", [
        "Parameterised source",
        "Explicit column types",
        "Fixed decimal for money",
    ]),
    ("Model · DAX", "Semantic model", [
        "Star + Calendar",
        "Selector tables",
        "Measures in 8 folders",
        "PVM and anomalies",
    ]),
    ("Power BI", "Report", [
        "Executive summary",
        "Cost drivers",
        "Unit economics",
        "About this report",
    ]),
]

n = len(stages)
margin = 0.35
gap = 0.42
bw = (W - 2 * margin - gap * (n - 1)) / n
by, bh = 1.25, 2.55

for i, (tag, title, lines) in enumerate(stages):
    x = margin + i * (bw + gap)
    highlight = i in (1, 2)
    box = FancyBboxPatch(
        (x, by), bw, bh,
        boxstyle="round,pad=0,rounding_size=0.12",
        linewidth=1.2,
        edgecolor=BLUE if highlight else BORDER,
        facecolor=BLUE_BG if highlight else "white",
    )
    ax.add_patch(box)
    ax.text(x + 0.18, by + bh - 0.32, tag.upper(), fontsize=8.5,
            color=BLUE_INK if highlight else MUTED, weight="medium")
    ax.text(x + 0.18, by + bh - 0.72, title, fontsize=13,
            color=BLUE_INK if highlight else INK, weight="semibold")
    for j, line in enumerate(lines):
        ax.text(x + 0.18, by + bh - 1.15 - j * 0.38, line, fontsize=9.2,
                color=BLUE_INK if highlight else GREY)
    if i < n - 1:
        x0 = x + bw + 0.04
        x1 = x + bw + gap - 0.04
        ax.add_patch(FancyArrowPatch((x0, by + bh / 2), (x1, by + bh / 2),
                                     arrowstyle="-|>", mutation_scale=13,
                                     color=MUTED, linewidth=1.3))

# business-rules bracket over the two SQL boxes
x_left = margin + 1 * (bw + gap)
x_right = margin + 2 * (bw + gap) + bw
ax.plot([x_left, x_left, x_right, x_right],
        [by + bh + 0.18, by + bh + 0.32, by + bh + 0.32, by + bh + 0.18],
        color=BLUE, linewidth=1.2)
ax.text((x_left + x_right) / 2, by + bh + 0.48,
        "All business rules live here: single source of truth",
        ha="center", fontsize=10, color=BLUE_INK, weight="medium")

# validation band
vy = 0.2
band = FancyBboxPatch((margin, vy), W - 2 * margin, 0.72,
                      boxstyle="round,pad=0,rounding_size=0.1",
                      linewidth=0, facecolor=PAGE)
ax.add_patch(band)
ax.text(margin + 0.25, vy + 0.36, "VALIDATED AT EVERY STEP", fontsize=8.5,
        color=MUTED, weight="medium", va="center")
ax.text(margin + 2.9, vy + 0.36,
        "Fact = raw export   ·   DAX family totals = BigQuery   ·   "
        "Monthly totals = Billing console   ·   Volume + Mix + Rate + SKU changes = real change",
        fontsize=9.8, color=INK, va="center")

plt.savefig("/home/claude/gcp-cost-intelligence/docs/architecture_wide.png",
            dpi=150, bbox_inches="tight", pad_inches=0.15, facecolor="white")
print("saved")

import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";

const parseDate = d3.timeParse("%Y-%m-%d");
const formatDate = d3.timeFormat("%-d %B %Y");
const formatDateKey = d3.timeFormat("%Y-%m-%d");
const amountFormat = new Intl.NumberFormat("en-US", {
  minimumFractionDigits: 3,
  maximumFractionDigits: 3,
});

const WEALTH_COLOR = "var(--color-info)";
const BELOW_COLOR = "var(--color-warning)";
const GRID_COLOR = "var(--color-tertiary)";
const SURFACE = "var(--color-container)";

// Where the marker labels sit above the plot (one row, each label over its
// own line), and the band of Hijri months below it. When they don't all
// fit side by side there, they move to a compact key above the chart
// (KEY_LINE high per line), each with a sample of its line.
const LABEL_ROW = 17;
const KEY_LINE = 16;
const KEY_SAMPLE = 16;
const LABEL_FONT_SIZE = 11;
const AXIS_BAND = 22;
const HIJRI_BAND = 18;

// Daily eligible wealth and Nisab share the same scale. A guide links each
// selected date to the readout below the plot, and the table lists key dates.
export default class extends Controller {
  static targets = ["canvas", "readout", "announcement"];
  static values = { data: Object, description: String };

  connect() {
    this._width = this.canvasTarget.clientWidth;
    this._draw();

    this._observer = new ResizeObserver(() => {
      const width = this.canvasTarget.clientWidth;
      if (width === this._width) return;
      this._width = width;
      clearTimeout(this._timer);
      this._timer = setTimeout(() => this._draw(), 120);
    });
    this._observer.observe(this.canvasTarget);

    // A morph refresh puts back the empty canvas the server rendered.
    this._onMorph = () => {
      if (!this.canvasTarget.querySelector("svg")) this._draw();
    };
    document.addEventListener("turbo:morph", this._onMorph);

    // Labels are measured; measure again once the page font has loaded.
    if (document.fonts?.status === "loading") {
      document.fonts.ready.then(() => {
        if (this._observer) this._draw();
      });
    }
  }

  disconnect() {
    this._observer?.disconnect();
    this._observer = null;
    clearTimeout(this._timer);
    document.removeEventListener("turbo:morph", this._onMorph);
  }

  dataValueChanged() {
    if (this._observer) this._draw();
  }

  _prepare() {
    const raw = this.dataValue;
    const points = (raw.points || []).map((p) => ({
      date: parseDate(p.d),
      wealth: p.w,
      debts: p.b || 0,
      nisab: p.n,
      hijri: p.h,
      comparison: p.c,
    }));
    if (points.length === 0) return null;

    return {
      points,
      from: parseDate(raw.from),
      to: parseDate(raw.to),
      asOf: parseDate(raw.as_of),
      currency: raw.currency,
      hawl: raw.hawl && {
        start: parseDate(raw.hawl.start),
        due: parseDate(raw.hawl.due),
        days: raw.hawl.days,
      },
      markers: (raw.markers || []).map((m) => ({
        ...m,
        date: parseDate(m.date),
      })),
      months: (raw.hijri_months || []).map((m) => ({
        ...m,
        from: parseDate(m.from),
        to: parseDate(m.to),
      })),
      labels: raw.labels || {},
      aria: raw.aria,
    };
  }

  _draw() {
    const canvas = this.canvasTarget;
    canvas.replaceChildren();
    this.readoutTarget.hidden = true;

    const data = this._prepare();
    const width = canvas.clientWidth;
    if (!data || width === 0) return;

    const compact = width < 520;
    const showHijri = !compact && data.months.length > 0;
    const margin = {
      top: 26,
      right: compact ? 8 : 16,
      bottom: AXIS_BAND + (showHijri ? HIJRI_BAND : 0) + 4,
      left: 44,
    };
    const height = canvas.clientHeight || 304;
    const plotBottom = height - margin.bottom;

    const x = d3
      .scaleTime()
      .domain([data.from, d3.timeDay.offset(data.to, 1)])
      .range([margin.left, width - margin.right]);
    const markerLayout = this._layoutMarkers(data, x, margin, width);
    margin.top = markerLayout.top;
    const maxValue =
      d3.max(data.points, (p) => Math.max(p.wealth ?? 0, p.nisab ?? 0)) || 1;
    const y = d3
      .scaleLinear()
      .domain([0, maxValue * 1.12])
      .nice(4)
      .range([plotBottom, margin.top]);

    const svg = d3
      .select(canvas)
      .append("svg")
      .attr("width", width)
      .attr("height", height)
      .attr("viewBox", `0 0 ${width} ${height}`)
      .attr(
        "class",
        "block font-sans text-secondary overflow-visible focus-ring",
      )
      .attr("role", "img")
      .attr("aria-label", data.aria || "")
      .attr("aria-describedby", this.descriptionValue || null)
      .attr("tabindex", 0);

    this._drawGrid(svg, y, margin, width, data.currency);
    this._drawSeries(svg, data, x, y, plotBottom);
    this._drawMarkers(svg, data, x, y, plotBottom, markerLayout);
    this._drawAxis(svg, x, plotBottom, compact);
    if (showHijri) this._drawHijri(svg, data, x, plotBottom, margin);
    this._drawInteraction(svg, data, x, y, margin, plotBottom, width);
  }

  _drawGrid(svg, y, margin, width, currency) {
    const ticks = y.ticks(4);
    const compactTicks = ticks[ticks.length - 1] >= 10000;
    const format = (v) => {
      if (v === 0) return "0";
      return compactTicks
        ? `${d3.format(",~r")(v / 1000)}K`
        : d3.format(",")(v);
    };

    const grid = svg.append("g").attr("aria-hidden", "true");
    grid
      .append("text")
      .attr("x", margin.left - 8)
      .attr("y", margin.top - 10)
      .attr("text-anchor", "end")
      .attr("fill", "currentColor")
      .attr("font-size", 10)
      .text(currency);
    grid
      .selectAll("line")
      .data(ticks)
      .join("line")
      .attr("x1", margin.left)
      .attr("x2", width - margin.right)
      .attr("y1", (d) => Math.round(y(d)) + 0.5)
      .attr("y2", (d) => Math.round(y(d)) + 0.5)
      .attr("stroke", GRID_COLOR)
      .attr("stroke-width", 1);
    grid
      .append("g")
      .attr("class", "privacy-sensitive")
      .selectAll("text")
      .data(ticks)
      .join("text")
      .attr("x", margin.left - 8)
      .attr("y", (d) => y(d))
      .attr("dy", "0.32em")
      .attr("text-anchor", "end")
      .attr("fill", "currentColor")
      .attr("font-size", 11)
      .style("font-variant-numeric", "tabular-nums")
      .text(format);
  }

  _drawSeries(svg, data, x, y, plotBottom) {
    const series = svg.append("g").attr("aria-hidden", "true");
    const hasWealth = (p) => p.wealth != null;
    const hasNisab = (p) => p.nisab != null;
    // Each day's value holds until the next day's: a step after each point,
    // with the last day carried to its own end.
    const last = data.points[data.points.length - 1];
    const points = [
      ...data.points,
      { ...last, date: d3.timeDay.offset(last.date, 1) },
    ];

    series
      .append("path")
      .datum(points)
      .attr("fill", WEALTH_COLOR)
      .attr("fill-opacity", 0.05)
      .attr(
        "d",
        d3
          .area()
          .defined(hasWealth)
          .curve(d3.curveStepAfter)
          .x((p) => x(p.date))
          .y0(plotBottom)
          .y1((p) => y(Math.max(0, p.wealth))),
      );
    // The shortfall: between the wealth line and the Nisab line, only on
    // days the money was really below that day's Nisab (and not all gone).
    // A day after such a run closes its last step.
    const below = (p) =>
      p != null &&
      p.wealth != null &&
      p.nisab != null &&
      p.wealth + p.debts > 0 &&
      p.wealth < p.nisab;
    const clipId = `zakat-shortfall-${Math.random().toString(36).slice(2)}`;
    series
      .append("clipPath")
      .attr("id", clipId)
      .append("path")
      .datum(points)
      .attr(
        "d",
        d3
          .area()
          .defined((p, i) => below(p) || below(points[i - 1]))
          .curve(d3.curveStepAfter)
          .x((p) => x(p.date))
          .y0((p, i) =>
            y(Math.max(0, below(p) ? p.wealth : points[i - 1].wealth)),
          )
          .y1(0),
      );
    series
      .append("path")
      .datum(points)
      .attr("clip-path", `url(#${clipId})`)
      .attr("fill", BELOW_COLOR)
      .attr("fill-opacity", 0.35)
      .attr(
        "d",
        d3
          .area()
          .defined(hasNisab)
          .curve(d3.curveStepAfter)
          .x((p) => x(p.date))
          .y0(plotBottom)
          .y1((p) => y(p.nisab)),
      );
    series
      .append("path")
      .datum(points)
      .attr("fill", "none")
      .attr("stroke", WEALTH_COLOR)
      .attr("stroke-width", 2)
      .attr("stroke-linejoin", "round")
      .attr("stroke-linecap", "round")
      .attr(
        "d",
        d3
          .line()
          .defined(hasWealth)
          .curve(d3.curveStepAfter)
          .x((p) => x(p.date))
          .y((p) => y(Math.max(0, p.wealth))),
      );
    series
      .append("path")
      .datum(points)
      .attr("class", "text-secondary")
      .attr("fill", "none")
      .attr("stroke", "currentColor")
      .attr("stroke-width", 1.5)
      .attr("stroke-dasharray", "4 3")
      .attr("stroke-linejoin", "round")
      .attr("stroke-linecap", "round")
      .attr(
        "d",
        d3
          .line()
          .defined(hasNisab)
          .curve(d3.curveStepAfter)
          .x((p) => x(p.date))
          .y((p) => y(p.nisab)),
      );
  }

  // How each marked date is drawn: the report date a solid line, the Hawl's
  // completion a lighter dashed one, the Hawl's start a thin line; the two
  // read apart without colour.
  _markerStyle(kind) {
    switch (kind) {
      case "as_of":
      case "as_of_due":
        return {
          className: "text-primary",
          width: 1.5,
          dash: null,
          weight: 600,
        };
      case "due":
        return {
          className: "text-secondary",
          width: 1,
          dash: "4 3",
          weight: 500,
        };
      default:
        return {
          className: "text-secondary",
          width: 1,
          dash: null,
          weight: 500,
        };
    }
  }

  // Where the marker labels go. Each label carries its date ("Report date ·
  // 29 Nov 2026") and sits over its own line, in one row. If any two would
  // overlap or one would run off the chart, every label moves to a compact
  // key above the chart instead, and the lines stay at their true dates.
  _layoutMarkers(data, x, margin, width) {
    this._measure ||= document.createElement("canvas").getContext("2d");
    const family = getComputedStyle(this.canvasTarget).fontFamily;
    const items = [...data.markers]
      .sort((a, b) => a.date - b.date)
      .map((marker) => {
        const style = this._markerStyle(marker.kind);
        const text = marker.when
          ? `${marker.label} · ${marker.when}`
          : marker.label;
        this._measure.font = `${style.weight} ${LABEL_FONT_SIZE}px ${family}`;
        return {
          ...marker,
          style,
          text,
          textWidth: this._measure.measureText(text).width,
          mx: Math.round(x(marker.date)) + 0.5,
        };
      });

    const placed = [];
    let fits = true;
    for (const item of items) {
      let anchor = "middle";
      let left = item.mx - item.textWidth / 2;
      if (left < margin.left - 4) {
        anchor = "start";
        left = item.mx - 4;
      } else if (item.mx + item.textWidth / 2 > width) {
        anchor = "end";
        left = Math.min(width, item.mx + 4) - item.textWidth;
      }
      const right = left + item.textWidth;
      const clear = placed.every(
        (p) => right + 12 < p.left || left - 12 > p.right,
      );
      if (!clear || left < 0 || right > width) {
        fits = false;
        break;
      }
      placed.push({ ...item, anchor, left, right });
    }
    if (fits) return { mode: "inline", top: 26, items: placed };

    let cursor = 0;
    let line = 0;
    const keyed = items.map((item) => {
      const itemWidth = KEY_SAMPLE + 6 + item.textWidth;
      const separateDate = item.when && itemWidth > width - 4;
      if (cursor > 0 && (separateDate || cursor + itemWidth > width - 4)) {
        line += 1;
        cursor = 0;
      }
      const placedItem = { ...item, kx: cursor, line, separateDate };
      if (separateDate) {
        line += 2;
      } else {
        cursor += itemWidth + 16;
      }
      return placedItem;
    });
    const lines = line + (cursor > 0 ? 1 : 0);
    return { mode: "key", top: lines * KEY_LINE + 22, items: keyed };
  }

  // A line per marked date at its true position, its label above it or in
  // the key; a dot where the wealth line crosses each marked day.
  _drawMarkers(svg, data, x, y, plotBottom, layout) {
    const group = svg.append("g").attr("aria-hidden", "true");
    const styleLine = (selection, style) =>
      selection
        .attr("class", style.className)
        .attr("stroke", "currentColor")
        .attr("stroke-width", style.width)
        .attr("stroke-dasharray", style.dash);
    const styleText = (selection, style) =>
      selection
        .attr("class", style.className)
        .attr("fill", "currentColor")
        .attr("font-size", LABEL_FONT_SIZE)
        .attr("font-weight", style.weight);

    for (const item of layout.items) {
      const style = item.style;
      if (layout.mode === "inline") {
        const textX =
          item.anchor === "middle"
            ? item.mx
            : item.anchor === "start"
              ? item.left
              : item.right;
        styleText(group.append("text"), style)
          .attr("x", textX)
          .attr("y", LABEL_ROW)
          .attr("text-anchor", item.anchor)
          .text(item.text);
      } else {
        const baseline = item.line * KEY_LINE + 12;
        const textX = item.kx + KEY_SAMPLE + 6;
        styleLine(group.append("line"), style)
          .attr("x1", item.kx)
          .attr("x2", item.kx + KEY_SAMPLE)
          .attr("y1", baseline - 4)
          .attr("y2", baseline - 4);
        styleText(group.append("text"), style)
          .attr("x", textX)
          .attr("y", baseline)
          .text(item.separateDate ? item.label : item.text);
        if (item.separateDate) {
          styleText(group.append("text"), style)
            .attr("x", textX)
            .attr("y", baseline + KEY_LINE)
            .text(item.when);
        }
      }

      styleLine(group.append("line"), style)
        .attr("x1", item.mx)
        .attr("x2", item.mx)
        .attr("y1", layout.mode === "inline" ? LABEL_ROW + 4 : layout.top - 4)
        .attr("y2", plotBottom);

      const point = data.points.find((p) => +p.date === +item.date);
      if (point?.wealth != null) {
        group
          .append("circle")
          .attr("cx", x(point.date))
          .attr("cy", y(Math.max(0, point.wealth)))
          .attr("r", 4)
          .attr("fill", WEALTH_COLOR)
          .attr("stroke", SURFACE)
          .attr("stroke-width", 2);
      }
    }
  }

  _drawAxis(svg, x, plotBottom, compact) {
    // A month label starts at its month; one too near the end is left out.
    const months = x
      .ticks(d3.timeMonth.every(compact ? 3 : 1))
      .filter((d) => x.range()[1] - x(d) >= 24);
    const axis = svg.append("g").attr("aria-hidden", "true");
    axis
      .append("line")
      .attr("x1", x.range()[0])
      .attr("x2", x.range()[1])
      .attr("y1", plotBottom + 0.5)
      .attr("y2", plotBottom + 0.5)
      .attr("stroke", GRID_COLOR);
    axis
      .selectAll("text")
      .data(months)
      .join("text")
      .attr("x", (d) => x(d))
      .attr("y", plotBottom + 15)
      .attr("text-anchor", "start")
      .attr("fill", "currentColor")
      .attr("font-size", 11)
      .text((d) =>
        d.getMonth() === 0 ? d3.timeFormat("%Y")(d) : d3.timeFormat("%b")(d),
      );
  }

  // A secondary calendar axis. Full Hijri dates are available in the readout.
  _drawHijri(svg, data, x, plotBottom, margin) {
    const top = plotBottom + AXIS_BAND;
    const band = svg.append("g").attr("aria-hidden", "true");
    band
      .append("text")
      .attr("x", margin.left - 8)
      .attr("y", top + HIJRI_BAND / 2)
      .attr("dy", "0.32em")
      .attr("text-anchor", "end")
      .attr("fill", "currentColor")
      .attr("font-size", 10)
      .text(data.labels.hijri || "");

    for (const month of data.months) {
      const left = x(month.from);
      const right = x(d3.timeDay.offset(month.to, 1));
      const monthWidth = right - left;
      if (monthWidth <= 0) continue;

      const tick = band.append("g");
      tick.append("title").text(month.name);
      tick
        .append("line")
        .attr("x1", left)
        .attr("x2", left)
        .attr("y1", top + 2)
        .attr("y2", top + HIJRI_BAND - 2)
        .attr("stroke", GRID_COLOR);
      const label = tick
        .append("text")
        .attr("x", left + monthWidth / 2)
        .attr("y", top + HIJRI_BAND / 2)
        .attr("dy", "0.32em")
        .attr("text-anchor", "middle")
        .attr("fill", "currentColor")
        .attr("font-size", 10)
        .text(month.short);
      if (label.node().getComputedTextLength() + 6 > monthWidth) label.remove();
    }
  }

  _drawInteraction(svg, data, x, y, margin, plotBottom, width) {
    const fields = Object.fromEntries(
      Array.from(
        this.readoutTarget.querySelectorAll("[data-field]"),
        (field) => [field.dataset.field, field],
      ),
    );

    const guide = svg
      .append("g")
      .attr("aria-hidden", "true")
      .style("display", "none");
    guide
      .append("line")
      .attr("class", "text-subdued")
      .attr("y1", margin.top)
      .attr("y2", plotBottom)
      .attr("stroke", "currentColor")
      .attr("stroke-width", 1);
    const wealthDot = guide
      .append("circle")
      .attr("r", 4)
      .attr("fill", WEALTH_COLOR)
      .attr("stroke", SURFACE)
      .attr("stroke-width", 2);
    const nisabDot = guide
      .append("circle")
      .attr("class", "text-primary")
      .attr("r", 4)
      .attr("fill", "currentColor")
      .attr("stroke", SURFACE)
      .attr("stroke-width", 2);

    const bisect = d3.bisector((p) => p.date).center;
    const lastIndex = data.points.length - 1;
    const reportIndex = bisect(data.points, data.asOf);
    let selectedIndex = reportIndex;
    let displayedIndex;

    const show = (i, { showGuide = true, announce = false } = {}) => {
      const index = Math.max(0, Math.min(lastIndex, i));
      if (displayedIndex !== index) {
        this._fillReadout(fields, data.points[index], data);
        displayedIndex = index;
      }
      guide.style("display", showGuide ? null : "none");
      if (announce) {
        this.announcementTarget.textContent = [
          fields.date.textContent,
          fields.hijri.textContent,
          `${data.labels.wealth}: ${fields.wealth.textContent}`,
          `${data.labels.nisab}: ${fields.nisab.textContent}`,
          fields.comparison.textContent,
        ]
          .filter(Boolean)
          .join(". ");
      }
      if (!showGuide) return index;

      const point = data.points[index];
      const px =
        x(point.date) +
        (x(d3.timeDay.offset(point.date, 1)) - x(point.date)) / 2;
      guide.select("line").attr("x1", px).attr("x2", px);
      wealthDot
        .attr("cx", px)
        .attr("cy", point.wealth == null ? -99 : y(Math.max(0, point.wealth)))
        .style("display", point.wealth == null ? "none" : null);
      nisabDot
        .attr("cx", px)
        .attr("cy", point.nisab == null ? -99 : y(point.nisab))
        .style("display", point.nisab == null ? "none" : null);
      return index;
    };
    const indexAt = (event) =>
      bisect(data.points, d3.timeDay.floor(x.invert(d3.pointer(event)[0])));
    const restoreSelection = () => {
      const focused = document.activeElement === svg.node();
      show(selectedIndex, {
        showGuide: focused || selectedIndex !== reportIndex,
      });
    };

    show(reportIndex, { showGuide: false });
    this.readoutTarget.hidden = false;

    svg
      .append("rect")
      .attr("x", margin.left)
      .attr("y", margin.top)
      .attr("width", Math.max(0, width - margin.left - margin.right))
      .attr("height", plotBottom - margin.top)
      .attr("fill", "transparent")
      .style("touch-action", "pan-y")
      .on("pointermove", (event) => show(indexAt(event)))
      .on("pointerup", (event) => {
        selectedIndex = show(indexAt(event), { announce: true });
      })
      .on("pointerleave pointercancel", restoreSelection);

    svg
      .on("focus", () => show(selectedIndex, { announce: true }))
      .on("blur", restoreSelection)
      .on("keydown", (event) => {
        const steps = {
          ArrowLeft: -1,
          ArrowRight: 1,
          PageUp: -30,
          PageDown: 30,
        };
        if (event.key in steps) {
          selectedIndex += steps[event.key] * (event.shiftKey ? 7 : 1);
        } else if (event.key === "Home") {
          selectedIndex = 0;
        } else if (event.key === "End") {
          selectedIndex = lastIndex;
        } else {
          return;
        }
        selectedIndex = show(selectedIndex, { announce: true });
        event.preventDefault();
      });
  }

  _fillReadout(fields, point, data) {
    const labels = data.labels;
    const amount = (value) =>
      value == null
        ? labels.not_known
        : `${amountFormat.format(value)} ${data.currency}`;
    fields.date.dateTime = formatDateKey(point.date);
    fields.date.textContent = formatDate(point.date);
    fields.hijri.textContent = point.hijri;
    fields.wealth.textContent = amount(point.wealth);
    fields.nisab.textContent = amount(point.nisab);
    fields.comparison.textContent = point.comparison;
    fields.debts.textContent =
      point.debts > 0 ? `${labels.debts}: −${amount(point.debts)}` : "";
    fields.hawl.textContent = "";
    if (
      data.hawl &&
      point.date >= data.hawl.start &&
      point.date <= data.hawl.due
    ) {
      const day = d3.timeDay.count(data.hawl.start, point.date);
      fields.hawl.textContent = labels.day_of_hawl
        .replace("%{day}", day)
        .replace("%{days}", data.hawl.days);
    }
    fields.details.hidden =
      !fields.debts.textContent && !fields.hawl.textContent;
  }
}

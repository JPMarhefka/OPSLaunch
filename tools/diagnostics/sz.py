"""Offline loader and standalone viewer for logged OPS243 speed/magnitude data."""

from __future__ import annotations

from dataclasses import asdict, dataclass
import html
import json
import math
from pathlib import Path
from typing import Any, Iterable

from .json_stream import JsonRecord, extract_json_objects


@dataclass
class SZPoint:
    capture: int
    time: float | None
    relative_ms: float | None
    speed: float
    magnitude: float
    unit: str
    rank: int
    source: str
    line: int
    offset: int
    raw: str
    trigger_relative_ms: float | None = None


@dataclass
class SZData:
    points: list[SZPoint]
    sample_time: float | None
    trigger_time: float | None
    units: list[str]
    warnings: list[str]
    records: int
    source: str
    captures: int = 1
    excluded_records: list[dict[str, Any]] | None = None
    capture_metadata: list[dict[str, Any]] | None = None

    def as_dict(self) -> dict[str, Any]:
        raw_records: list[dict[str, Any]] = []
        raw_ids: dict[tuple[str, int], int] = {}
        encoded_points: list[dict[str, Any]] = []
        for point in self.points:
            key = (point.source, point.offset)
            raw_id = raw_ids.get(key)
            if raw_id is None:
                raw_id = len(raw_records)
                raw_ids[key] = raw_id
                raw_records.append({"source": point.source, "line": point.line,
                                    "offset": point.offset, "raw": point.raw})
            item = asdict(point)
            item.pop("raw", None)
            item["raw_record"] = raw_id
            encoded_points.append(item)
        return {
            "schema": 1,
            "source": self.source,
            "sample_time": self.sample_time,
            "trigger_time": self.trigger_time,
            "units": self.units,
            "records": self.records,
            "captures": self.captures,
            "warnings": self.warnings,
            "raw_records": raw_records,
            "excluded_records": self.excluded_records or [],
            "capture_metadata": self.capture_metadata or [],
            "points": encoded_points,
        }


def _finite_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(float(value))


def load_sz(data: bytes | str, *, source: str = "<input>", max_points: int = 100_000) -> SZData:
    records = list(extract_json_objects(data, source=source, max_objects=max_points + 10))
    warnings = list(getattr(extract_json_objects, "warnings", []))
    headers: list[JsonRecord] = []
    speed_records: list[JsonRecord] = []
    for record in records:
        kind = record.value.get("type")
        if kind == "ops243_board_speed_magnitude" or ("sample_time" in record.value and kind != "speed_magnitude"):
            headers.append(record)
        elif kind == "speed_magnitude" or ("speed" in record.value and "magnitude" in record.value):
            speed_records.append(record)
    if not speed_records:
        warnings.append("no speed_magnitude records found; I/Q-only input cannot derive SZ")
    sample_markers: list[tuple[int, float]] = []
    trigger_markers: list[tuple[int, float]] = []
    for record in records:
        if _finite_number(record.value.get("sample_time")) and (
                record.value.get("type") != "speed_magnitude" or
                not ("speed" in record.value and "magnitude" in record.value)):
            sample = float(record.value["sample_time"])
            sample_markers.append((record.offset, sample))
        if _finite_number(record.value.get("trigger_time")):
            trigger_markers.append((record.offset, float(record.value["trigger_time"])))
    sample_time = sample_markers[0][1] if sample_markers else None
    trigger_time = trigger_markers[0][1] if trigger_markers else None
    if sample_time is None and speed_records:
        warnings.append("sample_time missing; relative times use fallback origin, not true capture-relative time")
    points: list[SZPoint] = []
    excluded_records: list[dict[str, Any]] = []
    units: list[str] = []
    capture_metadata: list[dict[str, Any]] = [{"capture": index, "sample_time": sample,
                         "trigger_time": None, "trigger_offset_ms": None}
                        for index, (_, sample) in enumerate(sample_markers)]
    first_sample_offset = sample_markers[0][0] if sample_markers else None
    excluded_seen: set[tuple[str, int]] = set()
    for record in speed_records:
        obj = record.value
        if first_sample_offset is not None and record.offset < first_sample_offset:
            # Preserve one raw record for the pre-capture stream, regardless
            # of whether its numeric timestamp happens to be larger.
            speeds = obj.get("speed")
            magnitudes = obj.get("magnitude")
            key = (record.source, record.offset)
            if key not in excluded_seen:
                excluded_seen.add(key)
                excluded_records.append({"source": record.source, "line": record.line,
                    "offset": record.offset, "raw": record.raw, "reason": "before first sample_time",
                    "pair_count": min(len(speeds), len(magnitudes)) if isinstance(speeds, list) and isinstance(magnitudes, list) else 0})
            continue
        marker_index = -1
        for index, (marker_offset, _) in enumerate(sample_markers):
            if marker_offset <= record.offset:
                marker_index = index
            else:
                break
        capture = max(0, marker_index)
        active_sample = sample_markers[marker_index][1] if marker_index >= 0 else None
        trigger_for_capture = None
        if marker_index >= 0:
            marker_offset = sample_markers[marker_index][0]
            next_offset = sample_markers[marker_index + 1][0] if marker_index + 1 < len(sample_markers) else None
            for trigger_offset, candidate in trigger_markers:
                if marker_offset <= trigger_offset and (next_offset is None or trigger_offset < next_offset):
                    trigger_for_capture = candidate
            capture_metadata[capture]["trigger_time"] = trigger_for_capture
            if trigger_for_capture is not None:
                capture_metadata[capture]["trigger_offset_ms"] = (trigger_for_capture - active_sample) * 1000.0
        unit = str(obj.get("unit", "unknown"))
        if unit == "unknown" and not isinstance(obj.get("speed"), list):
            unit = "unknown"
        if unit not in units:
            units.append(unit)
        speeds = obj.get("speed")
        magnitudes = obj.get("magnitude")
        if not isinstance(speeds, list) or not isinstance(magnitudes, list):
            warnings.append(f"non-array speed/magnitude at {record.source}:{record.line}")
            continue
        if len(speeds) != len(magnitudes):
            warnings.append(f"mismatched speed/magnitude arrays at {record.source}:{record.line}; paired prefix only")
        offset_value = obj.get("time_offset_ms")
        time_value = obj.get("time")
        offset_ms = float(offset_value) if _finite_number(offset_value) else None
        time_number = float(time_value) if _finite_number(time_value) else None
        if offset_ms is None and time_number is not None and active_sample is not None:
            offset_ms = (time_number - active_sample) * 1000.0
        elif offset_ms is None and time_number is not None:
            offset_ms = time_number * 1000.0
        for rank, (speed, magnitude) in enumerate(zip(speeds, magnitudes)):
            if not _finite_number(speed) or not _finite_number(magnitude):
                warnings.append(f"non-finite speed/magnitude at {record.source}:{record.line} index {rank}")
                continue
            if len(points) >= max_points:
                warnings.append(f"point limit reached ({max_points}); remaining points omitted")
                break
            # Streaming GS records before sample_time belong to the prior
            # stream, not this shot. Preserve the source in warnings but do
            # not graph them as capture-relative points.
            trigger_relative_ms = None
            if trigger_for_capture is not None and offset_ms is not None:
                trigger_relative_ms = offset_ms - (trigger_for_capture - active_sample) * 1000.0
            points.append(SZPoint(capture=capture, time=time_number, relative_ms=offset_ms,
                                  speed=float(speed), magnitude=float(magnitude), unit=unit,
                                  rank=rank + 1, source=record.source, line=record.line,
                                  offset=record.offset, raw=record.raw,
                                  trigger_relative_ms=trigger_relative_ms))
    if excluded_records:
        warnings.append("excluded speed records before sample_time (prior streaming data)")
    if len(units) > 1:
        warnings.append("mixed units present; plots keep each point's unit separately")
    return SZData(points=points, sample_time=sample_time, trigger_time=trigger_time,
                  units=units, warnings=warnings, records=len(speed_records), source=source,
                  captures=max(1, len(sample_markers)), excluded_records=excluded_records,
                  capture_metadata=capture_metadata)


def load_input(path: Path, *, max_bytes: int = 32 * 1024 * 1024, max_points: int = 100_000) -> SZData:
    """Load a direct dump, board JSONL, or a session/capture directory."""
    if max_bytes <= 0 or max_points <= 0:
        raise ValueError("max_bytes and max_points must be positive")
    selected = path
    selection_warning: str | None = None
    if path.is_dir():
        candidates = sorted(path.rglob("board-speed-magnitude.jsonl"))
        if candidates:
            selected = candidates[0]
            if len(candidates) > 1:
                selection_warning = f"multiple board files found ({len(candidates)}); selected {selected} deterministically"
        else:
            bins = sorted(path.rglob("rx.bin"))
            if bins:
                selected = bins[0]
                if len(bins) > 1:
                    selection_warning = f"multiple raw captures found ({len(bins)}); selected {selected} deterministically"
            else:
                candidates = sorted(path.rglob("*.jsonl"))
                selected = candidates[0] if candidates else path / "<directory>"
                if len(candidates) > 1:
                    selection_warning = f"multiple JSONL files found ({len(candidates)}); selected {selected} deterministically"
    if not selected.is_file():
        return SZData([], None, None, [], [f"input not found or has no readable board file: {path}"], 0, str(path), 0)
    size = selected.stat().st_size
    warnings: list[str] = []
    if size > max_bytes:
        warnings.append(f"input exceeds max bytes {max_bytes}; read prefix only")
    with selected.open("rb") as stream:
        payload = stream.read(max_bytes)
    result = load_sz(payload, source=str(selected), max_points=max_points)
    result.warnings[0:0] = ([selection_warning] if selection_warning else []) + warnings
    return result


def _safe_json(value: Any) -> str:
    return (json.dumps(value, ensure_ascii=True, separators=(",", ":"))
            .replace("<", "\\u003c").replace(">", "\\u003e")
            .replace("&", "\\u0026").replace("'", "\\u0027"))


def _next_output(directory: Path, name: str) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / name
    if not target.exists():
        return target
    stem, suffix = target.stem, target.suffix
    for index in range(2, 10_000):
        candidate = directory / f"{stem}-{index}{suffix}"
        if not candidate.exists():
            return candidate
    raise RuntimeError("unable to choose a non-overwriting output path")


def render_viewer(data: SZData, output_dir: Path, *, filename: str = "sz-viewer.html", overwrite: bool = False) -> Path:
    payload = _safe_json(data.as_dict())
    warning_html = "".join(f"<li>{html.escape(w)}</li>" for w in data.warnings)
    target = output_dir / filename if overwrite else _next_output(output_dir, filename)
    capture_options = '<option value="0" selected>capture 1</option>' + "".join(f'<option value="{index}">capture {index + 1}</option>' for index in range(1, max(1, data.captures))) + '<option value="all">all captures</option>'
    default_unit = data.units[0] if data.units else "all"
    unit_options = "".join(
        f'<option value="{html.escape(unit, quote=True)}"{" selected" if unit == default_unit else ""}>{html.escape(unit)}</option>' for unit in data.units)
    if not unit_options:
        unit_options = '<option value="all" selected>no unit</option>'
    display_notice = f'<p><em>Table display is capped at 10,000 selected points; normalized JSON retains {len(data.points)}.</em></p>' if len(data.points) > 10_000 else ""
    document = f'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>OPSLaunch SZ viewer</title><style>
body{{font:14px system-ui,sans-serif;margin:1rem;color:#17202a}}main{{max-width:1100px;margin:auto}}canvas{{width:100%;height:280px;border:1px solid #ccd}}table{{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}}th,td{{padding:.3rem;border-bottom:1px solid #ddd;text-align:right}}th:first-child,td:first-child{{text-align:left}}.warn{{background:#fff6df;padding:.5rem}}button{{margin:.2rem}}
</style></head><body><main><h1>OPSLaunch SZ speed/magnitude</h1>
<p>Source: <code>{html.escape(data.source)}</code>; records {data.records}; paired points {len(data.points)}; captures {data.captures}.</p>
<p>Native signed speed is shown by default. <label><input id="absolute" type="checkbox"> absolute-speed comparison view</label>
<label>Capture <select id="capture"><option value="all">all</option>{capture_options}</select></label>
<label>Unit <select id="unit">{unit_options}</select></label>
<button id="csv">Export CSV</button><button id="json">Export normalized JSON</button></p>
<div class="warn"><strong>Warnings</strong><ul>{warning_html or '<li>none</li>'}</ul></div>
<canvas id="speed" width="1000" height="280"></canvas><canvas id="mag" width="1000" height="240"></canvas>
{display_notice}<table><thead><tr><th>capture</th><th>relative ms</th><th>speed</th><th>magnitude</th><th>unit</th><th>rank</th><th>source line</th></tr></thead><tbody id="rows"></tbody></table>
<script>const DATA={payload};
const colors=['#1261a0','#e07a5f','#3a9d5d','#805ad5','#d69e2e','#555'];
function selected(){{const c=document.getElementById('capture').value,u=document.getElementById('unit').value;return DATA.points.filter(q=>(c==='all'||String(q.capture)===c)&&(u==='all'||q.unit===u))}}
function draw(id,key){{const c=document.getElementById(id),x=c.getContext('2d'),w=c.width,h=c.height;x.clearRect(0,0,w,h);const p=selected().filter(q=>q[key]!=null);if(!p.length)return;const xs=p.map(q=>q.relative_ms??0),ys=p.map(q=>key==='speed'?(document.getElementById('absolute').checked?Math.abs(q.speed):q.speed):q.magnitude);let xmin=xs[0],xmax=xs[0],ymin=ys[0],ymax=ys[0];xs.forEach(v=>{{xmin=Math.min(xmin,v);xmax=Math.max(xmax,v)}});ys.forEach(v=>{{ymin=Math.min(ymin,v);ymax=Math.max(ymax,v)}});xmax=xmax||1;x.strokeStyle='#888';x.beginPath();x.moveTo(42,10);x.lineTo(42,h-28);x.lineTo(w-8,h-28);x.stroke();p.forEach((q,i)=>{{const yv=key==='speed'?(document.getElementById('absolute').checked?Math.abs(q.speed):q.speed):q.magnitude;const px=42+(xs[i]-xmin)/(xmax-xmin||1)*(w-55),py=h-28-(yv-ymin)/(ymax-ymin||1)*(h-42);x.fillStyle=colors[(q.rank-1)%colors.length];x.beginPath();x.arc(px,py,3,0,7);x.fill()}});const cap=document.getElementById('capture').value;if(key==='speed'){{const metas=cap==='all'?DATA.capture_metadata:[DATA.capture_metadata[Number(cap)]];metas.forEach(meta=>{{if(meta&&meta.trigger_offset_ms!=null){{const tx=42+(meta.trigger_offset_ms-xmin)/(xmax-xmin||1)*(w-55);x.strokeStyle='#c53030';x.setLineDash([5,4]);x.beginPath();x.moveTo(tx,10);x.lineTo(tx,h-28);x.stroke();x.setLineDash([]);x.fillStyle='#c53030';x.fillText('trigger '+meta.trigger_offset_ms.toFixed(2)+' ms',tx+4,30)}}}})}}x.fillStyle='#17202a';x.fillText(String(ymax),5,18);x.fillText(String(ymin),5,h-30);x.fillText(key==='speed'?(document.getElementById('absolute').checked?'absolute speed':'signed speed')+' ('+(document.getElementById('unit').value==='all'?DATA.units.join(', '):document.getElementById('unit').value)+')':'magnitude',48,18);x.fillText('capture-relative ms'+(DATA.sample_time==null?' (fallback origin)':''),w-180,h-8)}}
function rows(){{const body=document.getElementById('rows');body.replaceChildren(...selected().slice(0,10000).map(q=>{{const tr=document.createElement('tr');[q.capture,q.relative_ms==null?'—':q.relative_ms.toFixed(3),q.speed,q.magnitude,q.unit,q.rank,`${{q.source}}:${{q.line}}`].forEach(v=>{{const td=document.createElement('td');td.textContent=String(v);td.title=(DATA.raw_records[q.raw_record]||{{}}).raw||'';tr.append(td)}});return tr}}))}}
function redraw(){{draw('speed','speed');draw('mag','magnitude');rows()}}document.getElementById('absolute').onchange=redraw;document.getElementById('capture').onchange=redraw;document.getElementById('unit').onchange=redraw;document.getElementById('csv').onclick=()=>{{const cell=v=>{{let s=String(v??'');if(typeof v !== 'number' && /^[=+\\-@]/.test(s))s="'"+s;return '"'+s.replaceAll('"','""')+'"'}};const h='capture,relative_ms,speed,magnitude,unit,rank,source,line\\n',b=selected().map(q=>[q.capture,q.relative_ms??'',q.speed,q.magnitude,q.unit,q.rank,q.source,q.line].map(cell).join(',')).join('\\n');download(h+b,'sz-points.csv','text/csv')}};document.getElementById('json').onclick=()=>download(JSON.stringify(DATA,null,2),'sz-normalized.json','application/json');function download(s,n,t){{const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([s],{{type:t}}));a.download=n;a.click()}}redraw();</script>
</main></body></html>'''
    target.write_text(document, encoding="utf-8")
    return target

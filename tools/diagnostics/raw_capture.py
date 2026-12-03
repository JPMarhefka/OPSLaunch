"""Validate and losslessly extract OPRC captures from phone diagnostic JSON."""
from __future__ import annotations

import argparse
import base64
import binascii
import csv
import json
from pathlib import Path
import struct
import zlib

MAX_BYTES = 31872
MAX_RETENTION = 100


def decode_capture(data: bytes, expected_crc: int) -> dict:
    if not 128 <= len(data) <= MAX_BYTES or data[:4] != b'OPRC':
        raise ValueError('invalid OPRC size or magic')
    version, header, total, sequence, timestamp, revision, sample_rate, ni, nq, ns, flags = struct.unpack_from('<HHIIQIIHHHH', data, 4)
    if version != 1 or header != 128 or total != len(data) or ni > 4096 or nq > 4096 or ns > 320:
        raise ValueError('invalid OPRC version, length or counts')
    if total != 128 + 2 * (ni + nq) + 48 * ns or flags & 0xf000 or data[125] != 1 or data[126:128] != b'\0\0':
        raise ValueError('invalid OPRC layout or flags')
    if flags & 0x80 and not flags & 0x40:
        raise ValueError('clipped flag without clipping evidence')
    for mask, start, end in [(1, 40, 48), (2, 48, 56), (4, 64, 72), (256, 80, 83), (512, 83, 86), (1024, 104, 116)]:
        if not flags & mask and any(data[start:end]): raise ValueError('absent scalar not zeroed')
    if not flags & 256 and any(data[86:96]): raise ValueError('absent ball selection not zeroed')
    if not flags & 512 and any(data[96:104]): raise ValueError('absent club selection not zeroed')
    if zlib.crc32(data) != expected_crc: raise ValueError('CRC mismatch')
    start = 128 + 2 * (ni + nq)
    for index in range(ns):
        p = start + index * 48
        sc, mc = data[p + 4], data[p + 5]
        if sc > 5 or mc > 5: raise ValueError('invalid peak counts')
        if any(data[p + 8 + 4 * sc:p + 28]) or any(data[p + 28 + 4 * mc:p + 48]):
            raise ValueError('unused peak slots are not zeroed')
    for mask, rec_offset, peak_offset in [(256, 80, 82), (512, 84, 83)]:
        if flags & mask:
            rec = struct.unpack_from('<H', data, rec_offset)[0]
            if rec >= ns or data[peak_offset] >= data[start + rec * 48 + 4]: raise ValueError('invalid selection index')
    return {'format': 'OPRC', 'version': version, 'sequence': sequence, 'device_timestamp_us': timestamp,
            'config_revision': revision, 'sample_rate_hz': sample_rate, 'sample_rate_source': 'configured',
            'i_count': ni, 'q_count': nq, 'sz_count': ns, 'flags': flags, 'byte_count': len(data),
            'crc32': expected_crc, 'trigger_offset_us': struct.unpack_from('<I', data, 72)[0],
            'selected_ball_record': struct.unpack_from('<H', data, 80)[0] if flags & 256 else None,
            'selected_ball_peak': data[82] if flags & 256 else None,
            'selected_club_record': struct.unpack_from('<H', data, 84)[0] if flags & 512 else None,
            'selected_club_peak': data[83] if flags & 512 else None,
            'ball_bucket_count': struct.unpack_from('<H', data, 86)[0] if flags & 256 else None,
            'spin_window_count': struct.unpack_from('<H', data, 116)[0],
            'candidate_count': struct.unpack_from('<H', data, 118)[0],
            'parser_reason': data[76], 'launch_evidence_omission': data[77], 'shot_rejection': data[78], 'spin_rejection': data[79],
            'threshold_tenths_mph': struct.unpack_from('<H', data, 120)[0],
            'trigger_magnitude': struct.unpack_from('<H', data, 122)[0], 'power_reduction': data[124],
            'sample_time_s': struct.unpack_from('<d', data, 40)[0] if flags & 1 else None,
            'trigger_time_s': struct.unpack_from('<d', data, 48)[0] if flags & 2 else None,
            'sz_base_time_s': struct.unpack_from('<d', data, 56)[0] if ns else None,
            'trigger_velocity': struct.unpack_from('<d', data, 64)[0] if flags & 4 else None,
            'selected_ball_speed_mph': struct.unpack_from('<d', data, 88)[0] if flags & 256 else None,
            'selected_club_speed_mph': struct.unpack_from('<d', data, 96)[0] if flags & 512 else None,
            'spin_rpm': struct.unpack_from('<d', data, 104)[0] if flags & 1024 else None,
            'spin_confidence': struct.unpack_from('<f', data, 112)[0] if flags & 1024 else None}


def extract_document(document: dict, output: Path) -> dict:
    section = document.get('raw_captures')
    if not isinstance(section, dict) or section.get('version') != 1: raise ValueError('missing or unsupported raw_captures section')
    captures = section.get('captures', []); incomplete = section.get('incomplete', [])
    if not isinstance(captures, list) or len(captures) > MAX_RETENTION or not isinstance(incomplete, list) or len(incomplete) > MAX_RETENTION:
        raise ValueError('invalid retention metadata')
    output.mkdir(parents=True, exist_ok=True)
    report = {'complete_count': 0, 'incomplete': incomplete, 'captures': []}
    for index, record in enumerate(captures):
        if not record.get('complete'): report['incomplete'].append(record); continue
        try:
            encoded = record['data_base64']
            if not isinstance(encoded, str) or len(encoded) > ((MAX_BYTES + 2) // 3) * 4: raise ValueError('base64 too large')
            data = base64.b64decode(encoded, validate=True)
            meta = decode_capture(data, int(record['crc32']))
            identity = record.get('identity')
            if not isinstance(identity, dict) or not isinstance(identity.get('deviceID'), str) or not identity['deviceID'] or \
               not isinstance(identity.get('connectionID'), str) or not identity['connectionID'] or \
               not isinstance(identity.get('token'), int) or identity['token'] <= 0 or \
               identity.get('sequence') != meta['sequence'] or identity.get('completedAtUS') != meta['device_timestamp_us']:
                raise ValueError('capture identity mismatch')
        except (KeyError, ValueError, TypeError, binascii.Error) as exc:
            raise ValueError(f'capture {index}: {exc}') from exc
        stem = f'capture-{index:03d}'
        meta['identity'] = {k: v for k, v in record.items() if k not in {'data_base64'}}
        (output / f'{stem}-metadata.json').write_text(json.dumps(meta, indent=2, allow_nan=False) + '\n')
        ni, nq, ns = meta['i_count'], meta['q_count'], meta['sz_count']
        with (output / f'{stem}-iq.csv').open('w', newline='') as f:
            writer = csv.writer(f, lineterminator='\n'); writer.writerow(['index', 'i_sample', 'q_sample'])
            for j in range(max(ni, nq)):
                writer.writerow([j, struct.unpack_from('<H', data, 128 + j*2)[0] if j < ni else '',
                                 struct.unpack_from('<H', data, 128 + ni*2 + j*2)[0] if j < nq else ''])
        with (output / f'{stem}-sz.csv').open('w', newline='') as f:
            writer = csv.writer(f, lineterminator='\n')
            writer.writerow(['record', 'time_offset_us', 'speed_count', 'magnitude_count', 'unit', 'flags'] +
                            [f'speed_{i}' for i in range(5)] + [f'speed_{i}_bits' for i in range(5)] +
                            [f'magnitude_{i}' for i in range(5)] + [f'magnitude_{i}_bits' for i in range(5)])
            start = 128 + (ni+nq)*2
            for j in range(ns):
                p = start+j*48; time, sc, mc, unit, flags = struct.unpack_from('<IBBBB', data, p)
                speed = [struct.unpack_from('<f', data, p+8+k*4)[0] if k < sc else '' for k in range(5)]
                sbits = [f'{struct.unpack_from("<I", data, p+8+k*4)[0]:08x}' if k < sc else '' for k in range(5)]
                magnitude = [struct.unpack_from('<f', data, p+28+k*4)[0] if k < mc else '' for k in range(5)]
                mbits = [f'{struct.unpack_from("<I", data, p+28+k*4)[0]:08x}' if k < mc else '' for k in range(5)]
                writer.writerow([j,time,sc,mc,unit,flags] + speed + sbits + magnitude + mbits)
        report['complete_count'] += 1; report['captures'].append({'index': index, 'sequence': meta['sequence'], 'crc32': meta['crc32']})
    (output / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('diagnostics_json', type=Path); parser.add_argument('output_directory', type=Path)
    args = parser.parse_args()
    extract_document(json.loads(args.diagnostics_json.read_text()), args.output_directory)


if __name__ == '__main__': main()

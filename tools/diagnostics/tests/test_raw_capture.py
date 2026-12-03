import base64
import json
import struct
import zlib
from pathlib import Path

import pytest

from tools.diagnostics.raw_capture import extract_document, decode_capture


def fixture():
    data = bytearray(128 + 4 + 4 + 48)
    data[:4] = b'OPRC'
    struct.pack_into('<HHIIQIIHHHH', data, 4, 1, 128, len(data), 7, 99, 11, 30000, 2, 2, 1, 0x38)
    data[125] = 1
    struct.pack_into('<HHHH', data, 128, 0, 65535, 123, 456)
    p = 136
    struct.pack_into('<IBBBB', data, p, 1234, 1, 1, 1, 0)
    struct.pack_into('<f', data, p + 8, -123.5)
    struct.pack_into('<f', data, p + 28, 9.25)
    return bytes(data)


def test_lossless_extraction_and_incomplete_metadata(tmp_path):
    b = fixture(); crc = zlib.crc32(b)
    doc = {'raw_captures': {'version': 1, 'captures': [{'id': 'test', 'complete': True,
            'data_base64': base64.b64encode(b).decode(), 'crc32': crc,
            'identity': {'deviceID':'radar','connectionID':'epoch','token':1,'sequence':7,'completedAtUS':99}}],
            'incomplete': [{'reason': 'disconnect'}]}}
    report = extract_document(doc, tmp_path)
    assert report['complete_count'] == 1
    assert report['incomplete'][0]['reason'] == 'disconnect'
    assert (tmp_path / 'capture-000-iq.csv').read_text().splitlines()[1:] == ['0,0,123', '1,65535,456']
    text = (tmp_path / 'capture-000-sz.csv').read_text()
    assert '-123.5' in text and 'c2f70000' in text
    assert json.loads((tmp_path / 'capture-000-metadata.json').read_text())['sequence'] == 7


def _record(data, token=1):
    return {'id': f'test-{token}', 'complete': True,
            'data_base64': base64.b64encode(data).decode(), 'crc32': zlib.crc32(data),
            'identity': {'deviceID': 'radar', 'connectionID': 'epoch', 'token': token,
                         'sequence': 7, 'completedAtUS': 99}}


def test_accepts_legacy_twenty_and_new_hundred_capture_exports(tmp_path):
    b = fixture()
    legacy = {'raw_captures': {'version': 1, 'captures': [_record(b, i) for i in range(1, 21)], 'incomplete': []}}
    assert extract_document(legacy, tmp_path / 'legacy')['complete_count'] == 20
    current = {'raw_captures': {'version': 1, 'captures': [_record(b, i) for i in range(1, 101)], 'incomplete': []}}
    report = extract_document(current, tmp_path / 'current')
    assert report['complete_count'] == 100
    assert report['captures'][0]['sequence'] == 7
    assert report['captures'][-1]['index'] == 99


def test_rejects_more_than_hundred_complete_or_incomplete_records(tmp_path):
    b = fixture()
    complete_overflow = {'raw_captures': {'version': 1, 'captures': [_record(b, i) for i in range(1, 102)], 'incomplete': []}}
    with pytest.raises(ValueError, match='invalid retention metadata'):
        extract_document(complete_overflow, tmp_path / 'complete-overflow')
    incomplete_overflow = {'raw_captures': {'version': 1, 'captures': [],
                                             'incomplete': [{'reason': str(i)} for i in range(101)]}}
    with pytest.raises(ValueError, match='invalid retention metadata'):
        extract_document(incomplete_overflow, tmp_path / 'incomplete-overflow')


def test_rejects_corrupt_bad_length_and_reserved_flags():
    b = fixture()
    with pytest.raises(ValueError): decode_capture(b, 0)
    with pytest.raises(ValueError): decode_capture(b[:-1], zlib.crc32(b[:-1]))
    bad = bytearray(b); bad[127] = 1
    with pytest.raises(ValueError): decode_capture(bytes(bad), zlib.crc32(bad))

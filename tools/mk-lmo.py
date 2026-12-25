#!/usr/bin/env python3
"""Compile a gettext .po file into the LuCI .lmo format.

LuCI reads translation catalogs from /usr/lib/lua/luci/i18n/<domain>.<lang>.lmo
and looks entries up by an unsigned 32bit hash ("Super Fast Hash") of the msgid.
The binary layout is described in openwrt/luci doc_gen/LMO.md:

    <payload: length-prefixed values, each 4 byte aligned>
    <index: hash(msgid), 1, offset, len           (16 bytes per entry)>
    <uint32: offset of the index>

Usage: mk-lmo.py input.po output.lmo
"""

import struct
import sys


def sfh(data):
    """Super Fast Hash, as used by LuCI."""
    n = len(data)
    if n <= 0:
        return 0

    def get16(off):
        return data[off] | (data[off + 1] << 8)

    h = n
    rem = n & 3
    i = 0
    for _ in range(n >> 2):
        h = (h + get16(i)) & 0xFFFFFFFF
        tmp = ((get16(i + 2) << 11) ^ h) & 0xFFFFFFFF
        h = (((h << 16) & 0xFFFFFFFF) ^ tmp) & 0xFFFFFFFF
        i += 4
        h = (h + (h >> 11)) & 0xFFFFFFFF

    if rem == 3:
        h = (h + get16(i)) & 0xFFFFFFFF
        h ^= (h << 16) & 0xFFFFFFFF
        h ^= data[i + 2] << 18
        h = (h + (h >> 11)) & 0xFFFFFFFF
    elif rem == 2:
        h = (h + get16(i)) & 0xFFFFFFFF
        h ^= (h << 11) & 0xFFFFFFFF
        h = (h + (h >> 17)) & 0xFFFFFFFF
    elif rem == 1:
        h = (h + data[i]) & 0xFFFFFFFF
        h ^= (h << 10) & 0xFFFFFFFF
        h = (h + (h >> 1)) & 0xFFFFFFFF

    h ^= (h << 3) & 0xFFFFFFFF
    h = (h + (h >> 5)) & 0xFFFFFFFF
    h ^= (h << 4) & 0xFFFFFFFF
    h = (h + (h >> 17)) & 0xFFFFFFFF
    h ^= (h << 25) & 0xFFFFFFFF
    h = (h + (h >> 6)) & 0xFFFFFFFF
    return h & 0xFFFFFFFF


def unquote(text):
    out = []
    i = 0
    while i < len(text):
        ch = text[i]
        if ch != '\\':
            out.append(ch)
            i += 1
            continue
        i += 1
        if i >= len(text):
            break
        esc = text[i]
        i += 1
        if esc == 'n':
            out.append('\n')
        elif esc == 't':
            out.append('\t')
        elif esc == 'r':
            out.append('\r')
        elif esc == '\\':
            out.append('\\')
        elif esc in '"\'':
            out.append(esc)
        else:
            out.append(esc)
    return ''.join(out)


def quoted(text):
    text = text.strip()
    if len(text) < 2 or not (text.startswith('"') and text.endswith('"')):
        raise SystemExit('expected a quoted string, got %r' % text)
    return unquote(text[1:-1])


def parse_po(path):
    entries = []
    msgid = None
    msgstr = None
    fuzzy = False
    field = None

    def flush():
        nonlocal msgid, msgstr, fuzzy, field
        if msgid is not None and msgstr and not fuzzy and msgid:
            entries.append((msgid, msgstr))
        msgid = msgstr = None
        fuzzy = False
        field = None

    with open(path, encoding='utf-8') as fh:
        for lineno, line in enumerate(fh, 1):
            line = line.rstrip('\n')
            stripped = line.strip()
            if not stripped:
                flush()
                continue
            if stripped.startswith('#'):
                if stripped.startswith('#,') and 'fuzzy' in stripped:
                    fuzzy = True
                continue
            if stripped.startswith('msgctxt'):
                field = 'ignore'
                continue
            if stripped.startswith('msgid_plural'):
                field = 'ignore'
                continue
            if stripped.startswith('msgid '):
                flush()
                msgid, field = quoted(stripped[6:]), 'msgid'
                continue
            if stripped.startswith('msgstr '):
                msgstr, field = quoted(stripped[7:]), 'msgstr'
                continue
            if stripped.startswith('msgstr['):
                field = 'ignore'
                continue
            if stripped.startswith('"'):
                text = quoted(stripped)
                if field == 'msgid':
                    msgid += text
                elif field == 'msgstr':
                    msgstr += text
                continue
            raise SystemExit('%s:%d: cannot parse %r' % (path, lineno, line))
    flush()
    return entries


def build(entries):
    payload = bytearray()
    index = []

    for msgid, msgstr in entries:
        value = msgstr.encode('utf-8')
        while len(payload) % 4:
            payload.append(0)
        index.append((sfh(msgid.encode('utf-8')), len(payload), len(value)))
        payload.extend(value)

    index.sort()
    table = bytearray()
    for key_hash, offset, length in index:
        table.extend(struct.pack('>IIII', key_hash, 1, offset, length))

    out = bytearray(payload)
    out.extend(table)
    out.extend(struct.pack('>I', len(payload)))
    return bytes(out)


def main(argv):
    if len(argv) != 3:
        raise SystemExit('usage: %s input.po output.lmo' % argv[0])
    entries = parse_po(argv[1])
    data = build(entries)
    with open(argv[2], 'wb') as fh:
        fh.write(data)
    print('%s: %d strings, %d bytes' % (argv[2], len(entries), len(data)))


if __name__ == '__main__':
    main(sys.argv)

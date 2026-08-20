#!/usr/bin/env python3
import ast
import os
import struct
import sys


def sfh_get16(data, pos):
	return data[pos] + (data[pos + 1] << 8)


def signed_byte(value):
	return value - 256 if value > 127 else value


def sfh_hash(text):
	data = text.encode('utf-8')
	length = len(data)
	if length <= 0:
		return 0

	h = length
	rem = length & 3
	blocks = length >> 2
	pos = 0

	for _ in range(blocks):
		h = (h + sfh_get16(data, pos)) & 0xffffffff
		tmp = ((sfh_get16(data, pos + 2) << 11) ^ h) & 0xffffffff
		h = (((h << 16) & 0xffffffff) ^ tmp) & 0xffffffff
		pos += 4
		h = (h + (h >> 11)) & 0xffffffff

	if rem == 3:
		h = (h + sfh_get16(data, pos)) & 0xffffffff
		h ^= (h << 16) & 0xffffffff
		h ^= (signed_byte(data[pos + 2]) << 18) & 0xffffffff
		h = (h + (h >> 11)) & 0xffffffff
	elif rem == 2:
		h = (h + sfh_get16(data, pos)) & 0xffffffff
		h ^= (h << 11) & 0xffffffff
		h = (h + (h >> 17)) & 0xffffffff
	elif rem == 1:
		h = (h + signed_byte(data[pos])) & 0xffffffff
		h ^= (h << 10) & 0xffffffff
		h = (h + (h >> 1)) & 0xffffffff

	h ^= (h << 3) & 0xffffffff
	h = (h + (h >> 5)) & 0xffffffff
	h ^= (h << 4) & 0xffffffff
	h = (h + (h >> 17)) & 0xffffffff
	h ^= (h << 25) & 0xffffffff
	h = (h + (h >> 6)) & 0xffffffff
	return h & 0xffffffff


def po_unquote(line):
	return ast.literal_eval(line[line.index('"'):])


def parse_po(path):
	messages = []
	msg = None
	current = None

	def finish():
		nonlocal msg
		if msg is not None:
			messages.append(msg)
		msg = None

	with open(path, 'r', encoding='utf-8') as f:
		for raw in f:
			line = raw.strip()
			if not line or line.startswith('#'):
				continue

			if line.startswith('msgctxt '):
				if msg and (msg.get('id') is not None or msg.get('str')):
					finish()
				msg = {'ctxt': po_unquote(line), 'id': None, 'id_plural': None, 'str': {}}
				current = ('ctxt', None)
			elif line.startswith('msgid_plural '):
				if msg is None:
					msg = {'ctxt': None, 'id': None, 'id_plural': None, 'str': {}}
				msg['id_plural'] = po_unquote(line)
				current = ('id_plural', None)
			elif line.startswith('msgid '):
				if msg and (msg.get('id') is not None or msg.get('str')):
					finish()
				if msg is None:
					msg = {'ctxt': None, 'id': None, 'id_plural': None, 'str': {}}
				msg['id'] = po_unquote(line)
				current = ('id', None)
			elif line.startswith('msgstr['):
				if msg is None:
					continue
				idx = int(line.split(']', 1)[0][7:])
				msg['str'][idx] = po_unquote(line)
				current = ('str', idx)
			elif line.startswith('msgstr '):
				if msg is None:
					continue
				msg['str'][0] = po_unquote(line)
				current = ('str', 0)
			elif line.startswith('"') and current and msg is not None:
				value = po_unquote(line)
				field, idx = current
				if field == 'str':
					msg['str'][idx] = msg['str'].get(idx, '') + value
				else:
					msg[field] = (msg.get(field) or '') + value

	finish()
	return messages


def pad4(data):
	return data + (b'\0' * ((4 - (len(data) % 4)) % 4))


def write_lmo(messages, out_path):
	payload = bytearray()
	entries = []

	for msg in messages:
		msgid = msg.get('id')
		msgstrs = msg.get('str') or {}
		if msgid is None:
			continue

		if msgid == '':
			header = msgstrs.get(0, '')
			for field in header.split('\\n'):
				if field.startswith('Plural-Forms: '):
					value = field[len('Plural-Forms: '):]
					encoded = value.encode('utf-8')
					entries.append((0, 0, len(payload), len(encoded)))
					payload.extend(pad4(encoded))
					break
			continue

		for idx, value in sorted(msgstrs.items()):
			if not value:
				continue
			if msg.get('ctxt') and msg.get('id_plural'):
				key = f"{msg['ctxt']}\x01{msgid}\x02{idx}"
			elif msg.get('ctxt'):
				key = f"{msg['ctxt']}\x01{msgid}"
			elif msg.get('id_plural'):
				key = f"{msgid}\x02{idx}"
			else:
				key = msgid

			if key == value:
				continue

			encoded = value.encode('utf-8')
			entries.append((sfh_hash(key), max(msgstrs.keys()) + 1, len(payload), len(encoded)))
			payload.extend(pad4(encoded))

	if not entries:
		if os.path.exists(out_path):
			os.unlink(out_path)
		return

	entries.sort(key=lambda item: item[0])
	os.makedirs(os.path.dirname(out_path), exist_ok=True)
	with open(out_path, 'wb') as out:
		out.write(payload)
		for entry in entries:
			out.write(struct.pack('!IIII', *entry))
		out.write(struct.pack('!I', len(payload)))


def main():
	if len(sys.argv) != 3:
		print(f"Usage: {sys.argv[0]} input.po output.lmo", file=sys.stderr)
		return 2
	write_lmo(parse_po(sys.argv[1]), sys.argv[2])
	return 0


if __name__ == '__main__':
	raise SystemExit(main())

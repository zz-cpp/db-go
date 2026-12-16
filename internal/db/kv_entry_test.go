package db

import (
	"bytes"
	"fmt"
	"io"
	"reflect"
	"slices"
	"testing"
	"testing/iotest"

	"github.com/stretchr/testify/assert"
)

func formatEntryBytes(b []byte) string {
	if b == nil {
		return "<nil>"
	}
	return fmt.Sprintf("%q", b)
}

func checkEntryUnchanged(t *testing.T, operation string, before, after Entry) {
	t.Helper()

	checkBytes := func(field string, old, current []byte) {
		t.Helper()
		if !reflect.DeepEqual(old, current) {
			t.Errorf("%s changed %s from %s to %s", operation, field, formatEntryBytes(old), formatEntryBytes(current))
		}
	}
	checkBytes("key", before.key, after.key)
	checkBytes("val", before.val, after.val)
	if before.deleted != after.deleted {
		t.Errorf("%s changed the deletion flag from %t to %t", operation, before.deleted, after.deleted)
	}
}

func TestEntryEncodeSet(t *testing.T) {
	// Testing strategy
	//
	// cover the cartesian product of these partitions for set records:
	// partition on key length: zero, nonzero
	// partition on val length: zero, nonzero
	//
	// cover the subdomains of these partitions:
	//  partition on nonempty key length: 1..255, 256..MaxUint32
	//  partition on nonempty val length in set records: 1..255, 256..MaxUint32
	//
	// Use lengths 255 and 256 for each field to exercise both sides
	// of the boundary where the second little-endian length byte becomes nonzero.
	// Compare the full record against independently specified bytes to check the
	// header, payload, and CRC32.

	key255 := bytes.Repeat([]byte{'k'}, 255)
	key256 := bytes.Repeat([]byte{'k'}, 256)
	val255 := bytes.Repeat([]byte{'v'}, 255)
	val256 := bytes.Repeat([]byte{'v'}, 256)

	cases := []struct {
		name     string
		entry    Entry
		wantWire []byte
	}{
		{
			name:     "covers empty key and empty value",
			entry:    Entry{},
			wantWire: []byte{0xae, 0x14, 0x09, 0xe6, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		},
		{
			name:     "covers empty key and nonempty value",
			entry:    Entry{val: []byte("v")},
			wantWire: []byte{0xda, 0x6f, 0xb0, 0x91, 0, 0, 0, 0, 1, 0, 0, 0, 0, 'v'},
		},
		{
			name:     "covers nonempty key and empty value",
			entry:    Entry{key: []byte("k")},
			wantWire: []byte{0x98, 0xbb, 0x28, 0xd6, 1, 0, 0, 0, 0, 0, 0, 0, 0, 'k'},
		},
		{
			name:  "covers key length 255 and value length 256",
			entry: Entry{key: key255, val: val256},
			wantWire: slices.Concat(
				[]byte{0xf2, 0x22, 0x36, 0x08, 0xff, 0, 0, 0, 0, 1, 0, 0, 0},
				key255, val256,
			),
		},
		{
			name:  "covers key length 256 and value length 255",
			entry: Entry{key: key256, val: val255},
			wantWire: slices.Concat(
				[]byte{0x00, 0x56, 0xbe, 0x85, 0, 1, 0, 0, 0xff, 0, 0, 0, 0},
				key256, val255,
			),
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			entry := tc.entry
			entry.key = bytes.Clone(tc.entry.key)
			entry.val = bytes.Clone(tc.entry.val)

			got := entry.Encode()
			if !bytes.Equal(got, tc.wantWire) {
				t.Fatalf("Entry.Encode() = % x, want % x", got, tc.wantWire)
			}
			// Changing the returned payload must leave the entry's data intact.
			const headerBytes = 13
			clear(got[headerBytes:])
			if got := entry.Encode(); !bytes.Equal(got, tc.wantWire) {
				t.Errorf("Entry.Encode() after editing its previous result = % x, want % x", got, tc.wantWire)
			}
		})
	}
}

func TestEntryEncodeDelete(t *testing.T) {
	// Testing strategy
	//
	// cover the cartesian product of these partitions for deletion records:
	//   partition on key length in deletion records: zero, nonzero
	//   partition on original val length in deletion records: zero, nonzero

	// For a given key, the encoded deletion is identical for both original values.
	wantDeleteK1 := []byte{0x4c, 0xd0, 0xfe, 0xe5, 2, 0, 0, 0, 0, 0, 0, 0, 1, 'k', '1'}
	wantDeleteEmptyKey := []byte{0x38, 0x24, 0x0e, 0x91, 0, 0, 0, 0, 0, 0, 0, 0, 1}

	cases := []struct {
		name     string
		entry    Entry
		wantWire []byte
	}{
		{
			name:     "covers nonempty key and empty original value",
			entry:    Entry{key: []byte("k1"), deleted: true},
			wantWire: wantDeleteK1,
		},
		{
			name:     "covers nonempty key and nonempty original value",
			entry:    Entry{key: []byte("k1"), val: []byte("old"), deleted: true},
			wantWire: wantDeleteK1,
		},
		{
			name:     "covers empty key and empty original value",
			entry:    Entry{deleted: true},
			wantWire: wantDeleteEmptyKey,
		},
		{
			name:     "covers empty key and nonempty original value",
			entry:    Entry{val: []byte("old"), deleted: true},
			wantWire: wantDeleteEmptyKey,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			entry := tc.entry
			entry.key = bytes.Clone(tc.entry.key)
			entry.val = bytes.Clone(tc.entry.val)

			if got := entry.Encode(); !bytes.Equal(got, tc.wantWire) {
				t.Errorf("Entry.Encode() bytes differ\n  got  [%2d bytes]  % x\n  want [%2d bytes]  % x",
					len(got), got, len(tc.wantWire), tc.wantWire)
			}
			checkEntryUnchanged(t, "Entry.Encode()", tc.entry, entry)
		})
	}
}

// QzBQWVJJOUhU https://trialofcode.org/

func TestEntryEncode(t *testing.T) {
	ent := Entry{key: []byte("k1"), val: []byte("xxx")}
	data := []byte{0xe9, 0xec, 0x4d, 0x9e, 2, 0, 0, 0, 3, 0, 0, 0, 0, 'k', '1', 'x', 'x', 'x'}

	assert.Equal(t, data, ent.Encode())

	decoded := Entry{}
	err := decoded.Decode(bytes.NewBuffer(data))
	assert.Nil(t, err)
	assert.Equal(t, ent, decoded)

	ent = Entry{key: []byte("k1"), deleted: true}
	data = []byte{0x4c, 0xd0, 0xfe, 0xe5, 2, 0, 0, 0, 0, 0, 0, 0, 1, 'k', '1'}

	assert.Equal(t, data, ent.Encode())

	decoded = Entry{}
	err = decoded.Decode(bytes.NewBuffer(data))
	assert.Nil(t, err)
	assert.Equal(t, ent, decoded)
}

func TestEntryDecodeIncompleted(t *testing.T) {
	// Testing strategy
	//
	// Cover the subdomains of these partitions:
	//   - Next record: absent, truncated header, truncated key,
	//     truncated value, complete.

	const (
		checksumBytes = 4
		headerBytes   = 13
		keyBytes      = 2
	)
	setWire := []byte{0x1a, 0xab, 0xe2, 0x39, 2, 0, 0, 0, 2, 0, 0, 0, 0, 'k', '1', 'v', '2'}

	cases := []struct {
		name    string
		wire    []byte
		wantErr error
	}{
		{
			name:    "covers absent record",
			wantErr: io.EOF,
		},
		{
			name:    "covers header truncated inside the checksum",
			wire:    setWire[:checksumBytes-1],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name:    "covers header missing the deletion flag",
			wire:    setWire[:headerBytes-1],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name:    "covers no key bytes after the header",
			wire:    setWire[:headerBytes],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name:    "covers partial key",
			wire:    setWire[:headerBytes+keyBytes-1],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name:    "covers no value bytes after a complete key",
			wire:    setWire[:headerBytes+keyBytes],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name:    "covers partial value",
			wire:    setWire[:len(setWire)-1],
			wantErr: io.ErrUnexpectedEOF,
		},
		{
			name: "covers complete record",
			wire: setWire,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			before := Entry{key: []byte("old-key"), val: []byte("old-value"), deleted: true}
			entry := before
			entry.key = bytes.Clone(before.key)
			entry.val = bytes.Clone(before.val)

			// A full record can arrive through several short reads.
			reader := iotest.OneByteReader(bytes.NewReader(tc.wire))
			if err := entry.Decode(reader); err != tc.wantErr {
				t.Errorf("Entry.Decode() with %d bytes returned %v, want %v", len(tc.wire), err, tc.wantErr)
			}
			if tc.wantErr != nil {
				checkEntryUnchanged(t, "Entry.Decode()", before, entry)
				return
			}
			if string(entry.key) != "k1" || string(entry.val) != "v2" || entry.deleted {
				t.Errorf("decoded key = %q, value = %q, deleted = %t, want %q, %q, false",
					entry.key, entry.val, entry.deleted, "k1", "v2")
			}
		})
	}
}

func TestEntryDecodeChecksumMismatch(t *testing.T) {
	// Testing strategy
	//
	// Cover the subdomains of these partitions:
	//   - Checksum of a complete record: matching, mismatched.
	//   - Record kind with a matching checksum: set, deletion.

	setWire := []byte{0x1a, 0xab, 0xe2, 0x39, 2, 0, 0, 0, 2, 0, 0, 0, 0, 'k', '1', 'v', '2'}
	deleteWire := []byte{0x4c, 0xd0, 0xfe, 0xe5, 2, 0, 0, 0, 0, 0, 0, 0, 1, 'k', '1'}
	badWire := bytes.Clone(setWire)
	badWire[len(badWire)-1] = '3' // Change the payload while keeping the stored CRC and lengths.

	cases := []struct {
		name    string
		wire    []byte
		want    Entry
		wantErr error
	}{
		{
			name: "covers matching checksum on a set record",
			wire: setWire,
			want: Entry{key: []byte("k1"), val: []byte("v2")},
		},
		{
			name: "covers matching checksum on a deletion record",
			wire: deleteWire,
			want: Entry{key: []byte("k1"), deleted: true},
		},
		{
			name:    "covers mismatched checksum on a complete record",
			wire:    badWire,
			wantErr: ErrBadSum,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			// Start with the opposite deletion flag to observe the update on success.
			before := Entry{key: []byte("old-key"), val: []byte("old-value"), deleted: !tc.want.deleted}
			entry := before
			entry.key = bytes.Clone(before.key)
			entry.val = bytes.Clone(before.val)

			if err := entry.Decode(bytes.NewReader(tc.wire)); err != tc.wantErr {
				t.Errorf("Entry.Decode() error = %v, want %v", err, tc.wantErr)
			}
			if tc.wantErr != nil {
				checkEntryUnchanged(t, "Entry.Decode()", before, entry)
				return
			}
			if !bytes.Equal(entry.key, tc.want.key) {
				t.Errorf("decoded key = %q, want %q", entry.key, tc.want.key)
			}
			if !reflect.DeepEqual(entry.val, tc.want.val) {
				t.Errorf("decoded val = %s, want %s", formatEntryBytes(entry.val), formatEntryBytes(tc.want.val))
			}
			if entry.deleted != tc.want.deleted {
				t.Errorf("decoded deletion flag = %t, want %t", entry.deleted, tc.want.deleted)
			}
		})
	}
}

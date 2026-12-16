package db

import (
	"encoding/binary"
	"errors"
	"hash/crc32"
	"io"
	"math"
)

const (
	maxLength uint64 = (1 << 32) - 1

	checksumSize    = 4
	keyLenSize      = 4
	valLenSize      = 4
	deletedFlagSize = 1

	checksumOffset    = 0
	keyLenOffset      = checksumOffset + checksumSize
	valLenOffset      = keyLenOffset + keyLenSize
	deletedFlagOffset = valLenOffset + valLenSize
	entryHeaderSize   = deletedFlagOffset + deletedFlagSize
)

// Entry represents a mutable set or deletion record.
type Entry struct {
	// Rep invariant:
	//   len(key) and len(val) are each at most maxLength.
	// Abstraction function:
	//   AF(key, val, deleted) removes key when deleted is true and sets key
	//   to val otherwise. A nil slice represents an empty byte sequence.
	// Safety from rep exposure:
	//   The slices are unexported. Encode copies the payload into a new slice.
	//   Decode fills new slices through io.Reader, which may not retain them.
	key     []byte
	val     []byte
	deleted bool
}

// Encode returns a fresh byte slice containing the record's binary encoding.
//
// The header contains the CRC32-IEEE, the key and value lengths as
// little-endian uint32s, and the deletion flag. The payload contains the key
// followed by the value for a set record. The checksum covers the bytes
// after its field.
func (ent *Entry) Encode() []byte {
	// precondition
	if ent == nil {
		panic("db: Entry.Encode called on a nil receiver")
	}
	key, val, deleted := ent.key, ent.val, ent.deleted
	keyLen := uint(len(key))

	if keyLen > uint(maxLength) || uint(len(val)) > uint(maxLength) {
		panic("db: Entry.Encode key or value length exceeds uint32")
	}

	if deleted {
		val = nil
	}
	valLen := uint(len(val))

	const maxPayloadSize = uint(math.MaxInt - entryHeaderSize)
	// Check that the value fits before subtracting its length from the payload limit.
	if valLen > maxPayloadSize || keyLen > maxPayloadSize-valLen {
		panic("db: Entry.Encode record length exceeds int")
	}

	size := entryHeaderSize + keyLen + valLen
	data := make([]byte, entryHeaderSize, size)
	binary.LittleEndian.PutUint32(data[keyLenOffset:valLenOffset], uint32(keyLen))
	binary.LittleEndian.PutUint32(data[valLenOffset:deletedFlagOffset], uint32(valLen))
	if deleted {
		data[deletedFlagOffset] = 1
	}

	data = append(data, key...)
	data = append(data, val...)
	if uint(len(data)) != size {
		panic("db: Entry.Encode produced an unexpected record length")
	}

	checksum := crc32.ChecksumIEEE(data[keyLenOffset:])
	binary.LittleEndian.PutUint32(data[checksumOffset:keyLenOffset], checksum)
	return data
}

// ErrBadSum indicates that a record's checksum does not match its contents.
var ErrBadSum = errors.New("bad checksum")

// Decode reads one encoded key-value record from r into the receiver.
//
// require: The receiver and r must be non-nil.
//
// effects: If r provides a complete record in the format described by
// [Entry.Encode], Decode returns nil and replaces the receiver's key,
// value, and deletion flag. The value of a deletion record is nil.
//   - If err == io.EOF, the r is empty.
//   - If err == io.ErrUnexpectedEOF, the r is incomplete.
//   - If err == nil, the r is read completely.
//   - If err == ErrBadSum, the check sum in r mismatched with fields in r
func (ent *Entry) Decode(r io.Reader) error {
	if ent == nil {
		panic("db: Entry.Encode called on a nil receiver")
	}

	var head [entryHeaderSize]byte

	var err error
	// err == io.EOF, read 0.
	// err == io.ErrUnexpectedEOF, read < len(buf)
	if _, err := io.ReadFull(r, head[:]); err != nil {
		return err
	}

	keyLen := binary.LittleEndian.Uint32(head[keyLenOffset : keyLenOffset+keyLenSize])

	valLen := binary.LittleEndian.Uint32(head[valLenOffset : valLenOffset+valLenSize])

	deleted := head[deletedFlagOffset] != 0

	readField := func(buf []byte) error {
		_, err := io.ReadFull(r, buf)
		if err == io.EOF {
			return io.ErrUnexpectedEOF
		}
		return err
	}

	key := make([]byte, keyLen)
	var val []byte

	if err = readField(key); err != nil {
		return err
	}

	if !deleted {
		val = make([]byte, valLen)
		if err = readField(val); err != nil {
			return err
		}
	}

	computeChecksum := func(bufs ...[]byte) uint32 {
		h := crc32.NewIEEE()
		for _, buf := range bufs {
			h.Write(buf)
		}
		return h.Sum32()
	}

	want := binary.LittleEndian.Uint32(head[checksumOffset:keyLenOffset])
	got := computeChecksum(head[keyLenOffset:], key, val)

	if want != got {
		return ErrBadSum
	}

	ent.key = key
	ent.val = val
	ent.deleted = deleted

	return nil
}

// QzBQWVJJOUhU https://trialofcode.org/

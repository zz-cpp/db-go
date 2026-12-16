package db

import (
	"io"
	"os"
)

type Log struct {
	FileName string
	fp       *os.File
}

func (log *Log) Open() (err error) {
	log.fp, err = createFileSync(log.FileName)
	return err
}

func (log *Log) Close() error {
	return log.fp.Close()
}

func (log *Log) Write(ent *Entry) error {
	if _, err := log.fp.Write(ent.Encode()); err != nil {
		return err
	}

	return log.fp.Sync()
}

// Read decodes the next valid log entry.
//
// If eof is true, replay must stop because the log has
// ended or an incomplete record was encountered.
//
// If eof is false and err is nil, ent contains a valid record.
//
// Other I/O errors are propagated to the caller.
func (log *Log) Read(ent *Entry) (eof bool, err error) {
	err = ent.Decode(log.fp)
	switch err {
	case nil:
		return false, nil
	case io.EOF:
		return true, nil
	case io.ErrUnexpectedEOF, ErrBadSum:
		return true, nil
	default:
		return false, err
	}
}

// QzBQWVJJOUhU https://trialofcode.org/

//go:build unix

package db

import (
	"errors"
	"os"
	"path/filepath"
	"syscall"
)

// createFileSync opens or creates a file and syncs its parent directory.
func createFileSync(file string) (*os.File, error) {
	fp, err := os.OpenFile(file, os.O_RDWR|os.O_CREATE, 0o644)
	if err != nil {
		return nil, err
	}
	if err := syncDir(file); err != nil {
		return nil, errors.Join(err, fp.Close())
	}
	return fp, nil
}

func syncDir(file string) error {
	dir, err := os.OpenFile(filepath.Dir(file), os.O_RDONLY|syscall.O_DIRECTORY, 0)
	if err != nil {
		return err
	}
	err = dir.Sync()
	return errors.Join(err, dir.Close())
}

// QzBQWVJJOUhU https://trialofcode.org/

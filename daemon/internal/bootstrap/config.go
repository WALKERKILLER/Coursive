package bootstrap

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"sync"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

const (
	fieldLibrary  = "library_root"
	fieldMove     = "library_move"
	fieldPrevious = "library_previous"
	fieldMoved    = "library_moved_from"
)

// editConfig publishes config.json once with every change made by edit. Other
// versions may own additional fields. A damaged selection must never silently
// start a different library.
func editConfig(ctx context.Context, dataDir string, edit func(configFields) error) error {
	configLock.Lock()
	defer configLock.Unlock()
	fields, err := readConfig(ctx, dataDir)
	if err != nil {
		return err
	}
	if err = edit(fields); err != nil {
		return err
	}
	data, err := json.MarshalIndent(fields, "", "  ")
	if err != nil {
		return err
	}
	dir, err := os.OpenRoot(dataDir)
	if err != nil {
		return err
	}
	defer dir.Close()
	return filecommit.PrivateBytes(dir, configName, data)
}

const configName = "config.json"

// configLock orders each read, change and publication within this process.
var configLock sync.Mutex

func readConfig(ctx context.Context, dataDir string) (configFields, error) {
	dir, err := os.OpenRoot(dataDir)
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	fields := configFields{}
	if _, err = vault.ReadLibraryJSON(ctx, dir, configName, 0, &fields); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	if fields == nil {
		return nil, vault.ErrInvalidRecord
	}
	return fields, nil
}

type configFields map[string]json.RawMessage

func (f configFields) text(name string) (string, error) {
	raw, ok := f[name]
	if !ok {
		return "", nil
	}
	var stored *string
	if json.Unmarshal(raw, &stored) != nil || stored == nil {
		return "", vault.ErrInvalidRecord
	}
	return *stored, nil
}

// set stores a value and drops the field for an empty string.
func (f configFields) set(name, value string) {
	if value == "" {
		delete(f, name)
		return
	}
	f[name], _ = json.Marshal(value)
}

func selectLibrary(ctx context.Context, opts Options) (string, error) {
	var selected string
	err := editConfig(ctx, opts.DataDir, func(fields configFields) (err error) {
		if selected, err = fields.text(fieldLibrary); err != nil {
			return err
		}
		if opts.Library != "" {
			selected = opts.Library
		} else if selected, err = recoverMove(fields, selected); err != nil {
			return err
		}
		if selected == "" {
			selected = opts.DefaultLibrary
		}
		fields[fieldLibrary], err = json.Marshal(selected)
		return err
	})
	return selected, err
}

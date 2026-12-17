package store

import (
	"context"
	"database/sql"
	"strings"
)

// Providers can list courses long before a learner downloads the first file.
// Persist only provider fields. Local directory bindings come from manifests.
type providerRows struct{ table, columns string }

var providerCourses = providerRows{"courses", "id,source,url,title,teacher,teachers_json,college,term,thumb,start_at,end_at,lecture_total,progress,last_sub_id,last_learn_at,synced_at"}
var providerLectures = providerRows{"lectures", "id,course_id,title,date,begin_at,end_at,lecturer,room,has_playback,url,synced_at"}

func (p providerRows) initialize(db *sql.DB) error {
	dest := "learning.provider_" + p.table
	_, err := db.Exec("CREATE TABLE IF NOT EXISTS " + dest + " AS SELECT " + p.columns + " FROM main." + p.table + " WHERE 0;" +
		"CREATE UNIQUE INDEX IF NOT EXISTS learning.provider_" + p.table + "_id ON provider_" + p.table + "(id);" +
		"INSERT OR IGNORE INTO " + dest + " SELECT " + p.columns + " FROM main." + p.table + " WHERE synced_at>0")
	return err
}

func (p providerRows) save(ctx context.Context, tx *sql.Tx, id string) error {
	_, err := tx.ExecContext(ctx, "INSERT OR REPLACE INTO learning.provider_"+p.table+" SELECT "+p.columns+" FROM main."+p.table+" WHERE id=?", id)
	return err
}

func (s *Store) RestoreProviderCatalog(ctx context.Context) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, p := range []providerRows{providerCourses, providerLectures} {
		var updates []string
		for _, col := range strings.Split(p.columns, ",")[1:] {
			updates = append(updates, col+"=excluded."+col)
		}
		q := "INSERT INTO main." + p.table + "(" + p.columns + ") SELECT " + p.columns + " FROM learning.provider_" + p.table +
			" WHERE true ON CONFLICT(id) DO UPDATE SET " + strings.Join(updates, ",") + " WHERE excluded.synced_at>" + p.table + ".synced_at"
		if _, err := tx.ExecContext(ctx, q); err != nil {
			return err
		}
	}
	return tx.Commit()
}

package main

import (
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"regexp"

	"github.com/pkg/sftp"
)

type stageRecord struct {
	Version     int    `json:"version"`
	ID          string `json:"id"`
	Path        string `json:"path"`
	Destination string `json:"destination"`
	LocalRoot   string `json:"localRoot,omitempty"`
	Created     bool   `json:"created"`
}

var stageIDPattern = regexp.MustCompile(`^[a-f0-9]{32}$`)

func saveStage(directory string, record stageRecord) (string, error) {
	if directory == "" {
		return "", nil
	} // Direct library tests do not persist UI tasks.
	if !filepath.IsAbs(directory) {
		return "", errors.New("恢复记录目录必须是绝对路径")
	}
	data, err := json.Marshal(record)
	if err != nil {
		return "", err
	}
	name := filepath.Join(directory, record.ID+".json")
	f, err := os.CreateTemp(directory, ".record-")
	if err != nil {
		return "", err
	}
	temp := f.Name()
	defer os.Remove(temp)
	if _, err = f.Write(data); err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return "", err
	}
	if closeErr != nil {
		return "", closeErr
	}
	if err = os.Rename(temp, name); err != nil {
		return "", err
	}
	return name, nil
}
func cleanStage(c *sftp.Client, filename string) error {
	// Manifest reads are local and bounded; no directory scan or filename wildcard deletion.
	if !filepath.IsAbs(filename) || filepath.Ext(filename) != ".json" {
		return errors.New("无效恢复记录")
	}
	f, err := os.Open(filename)
	if err != nil {
		return err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return err
	}
	if info.Size() > 64*1024 {
		return errors.New("恢复记录过大")
	}
	var r stageRecord
	decoder := json.NewDecoder(f)
	decoder.DisallowUnknownFields()
	if err = decoder.Decode(&r); err != nil {
		return err
	}
	if r.Version != 1 || !stageIDPattern.MatchString(r.ID) || filepath.Base(filename) != r.ID+".json" ||
		path.Base(r.Path) != ".filemanager-"+r.ID+".part" || !validPath(r.Path) || !validPath(r.Destination) ||
		path.Dir(r.Path) != path.Dir(r.Destination) {
		return errors.New("恢复记录与临时路径不匹配，拒绝清理")
	}
	fs := filesystem{remote: c}
	if r.LocalRoot != "" {
		if !filepath.IsAbs(r.LocalRoot) {
			return errors.New("无效本地恢复目录")
		}
		root, e := os.OpenRoot(r.LocalRoot)
		if e != nil {
			return e
		}
		defer root.Close()
		fs = filesystem{root: root}
	} else if !path.IsAbs(r.Path) {
		return errors.New("远程临时路径必须为绝对路径")
	}
	staged, err := fs.stat(r.Path)
	if os.IsNotExist(err) {
		return os.Remove(filename)
	}
	if err != nil {
		return err
	}
	if !r.Created || !staged.Mode().IsRegular() {
		return errors.New("无法确认临时文件归属或文件类型，保留记录供人工核对")
	}
	if err = fs.remove(r.Path, false); err != nil {
		return err
	}
	return os.Remove(filename)
}

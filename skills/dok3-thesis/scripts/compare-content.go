package main

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/xml"
	"fmt"
	"io"
	"os"
	"path"
	"slices"
	"strings"
	"unicode/utf8"
)

type format struct {
	body, namespace, table, row, cell, picture, media string
}

type content struct {
	text      strings.Builder
	cells     []string
	structure []string
	images    []string
}

func readBody(r io.Reader, f format, result *content) error {
	decoder := xml.NewDecoder(r)
	var activeCells []int
	textDepth := 0
	for {
		token, err := decoder.Token()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
		switch v := token.(type) {
		case xml.StartElement:
			if v.Name.Space != f.namespace {
				continue
			}
			switch v.Name.Local {
			case "t":
				textDepth++
			case f.cell:
				activeCells = append(activeCells, len(result.cells))
				result.cells = append(result.cells, "")
				result.structure = append(result.structure, "cell")
			case f.table, f.row, f.picture:
				result.structure = append(result.structure, v.Name.Local)
			}
		case xml.EndElement:
			if v.Name.Space != f.namespace {
				continue
			}
			switch v.Name.Local {
			case "t":
				textDepth--
			case f.cell:
				activeCells = activeCells[:len(activeCells)-1]
				result.structure = append(result.structure, "/cell")
			case f.table, f.row:
				result.structure = append(result.structure, "/"+v.Name.Local)
			}
		case xml.CharData:
			if textDepth > 0 {
				result.text.Write(v)
				for _, index := range activeCells {
					result.cells[index] += string(v)
				}
			}
		}
	}
}

func readPackage(filename string, f format) (*content, error) {
	archive, err := zip.OpenReader(filename)
	if err != nil {
		return nil, err
	}
	defer archive.Close()

	result := new(content)
	var bodies []*zip.File
	for _, entry := range archive.File {
		if match, _ := path.Match(f.body, entry.Name); match {
			bodies = append(bodies, entry)
		}
		if !entry.FileInfo().IsDir() && strings.HasPrefix(entry.Name, f.media) {
			r, err := entry.Open()
			if err != nil {
				return nil, err
			}
			digest := sha256.New()
			_, err = io.Copy(digest, r)
			r.Close()
			if err != nil {
				return nil, err
			}
			result.images = append(result.images, fmt.Sprintf("%x", digest.Sum(nil)))
		}
	}
	if len(bodies) == 0 {
		return nil, fmt.Errorf("본문 XML을 찾을 수 없음: %s", f.body)
	}
	slices.SortFunc(bodies, func(a, b *zip.File) int {
		// section2.xml precedes section10.xml.
		if len(a.Name) != len(b.Name) {
			return len(a.Name) - len(b.Name)
		}
		return strings.Compare(a.Name, b.Name)
	})
	for _, entry := range bodies {
		r, err := entry.Open()
		if err != nil {
			return nil, err
		}
		err = readBody(r, f, result)
		r.Close()
		if err != nil {
			return nil, fmt.Errorf("%s: %w", entry.Name, err)
		}
	}
	for i, value := range result.structure {
		if value == f.picture {
			result.structure[i] = "picture"
		}
	}
	slices.Sort(result.images)
	return result, nil
}

func run(args []string) int {
	if len(args) != 2 {
		fmt.Fprintln(os.Stderr, "사용법: go run ./scripts/compare-content.go 원본.docx 변환본.hwpx")
		return 2
	}
	formats := []format{
		{"word/document.xml", "http://schemas.openxmlformats.org/wordprocessingml/2006/main", "tbl", "tr", "tc", "drawing", "word/media/"},
		{"Contents/section*.xml", "http://www.hancom.co.kr/hwpml/2011/paragraph", "tbl", "tr", "tc", "pic", "BinData/"},
	}
	documents := make([]*content, len(formats))
	for i, f := range formats {
		doc, err := readPackage(args[i], f)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: %v\n", args[i], err)
			return 2
		}
		documents[i] = doc
	}
	a, b := documents[0], documents[1]
	text := a.text.String() == b.text.String()
	tables := slices.Equal(a.structure, b.structure)
	cells := slices.Equal(a.cells, b.cells)
	images := slices.Equal(a.images, b.images)
	fmt.Printf("본문 일치: %t (%d / %d자)\n", text, utf8.RuneCountInString(a.text.String()), utf8.RuneCountInString(b.text.String()))
	fmt.Printf("표 구조 및 그림 순서 일치: %t\n", tables)
	fmt.Printf("표 셀 일치: %t (%d / %d셀)\n", cells, len(a.cells), len(b.cells))
	fmt.Printf("내장 파일 바이트 일치: %t (%d / %d개, 순서 무관)\n", images, len(a.images), len(b.images))
	if text && tables && cells && images {
		return 0
	}
	return 1
}

func main() {
	os.Exit(run(os.Args[1:]))
}

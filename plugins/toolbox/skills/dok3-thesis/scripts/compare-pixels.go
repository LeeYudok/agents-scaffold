package main

import (
	"encoding/xml"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"os"
)

func checkSVG(name string) error {
	file, err := os.Open(name)
	if err != nil {
		return err
	}
	defer file.Close()
	decoder := xml.NewDecoder(file)
	root := false
	text := false
	for {
		token, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
		element, ok := token.(xml.StartElement)
		if !ok {
			continue
		}
		if !root {
			if element.Name.Local != "svg" || element.Name.Space != "http://www.w3.org/2000/svg" {
				return fmt.Errorf("SVG 루트가 없음")
			}
			root = true
		}
		switch element.Name.Local {
		case "image", "feImage", "foreignObject":
			return fmt.Errorf("외부 또는 래스터 콘텐츠 요소: %s", element.Name.Local)
		case "text":
			text = true
		}
	}
	if !root || !text {
		return fmt.Errorf("편집 가능한 텍스트 요소가 없음")
	}
	return nil
}

func readPNG(name string) (image.Image, error) {
	file, err := os.Open(name)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	return png.Decode(file)
}

func run(args []string) int {
	if len(args) != 3 {
		fmt.Fprintln(os.Stderr, "사용법: go run compare-pixels.go 도식.svg 원본.png 렌더.png")
		return 2
	}
	if err := checkSVG(args[0]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	original, err := readPNG(args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	rendered, err := readPNG(args[2])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	bounds := original.Bounds()
	if bounds.Size() != rendered.Bounds().Size() {
		fmt.Printf("크기 불일치: 원본 %v, 렌더 %v\n", bounds.Size(), rendered.Bounds().Size())
		return 1
	}
	differences := 0
	for y := 0; y < bounds.Dy(); y++ {
		for x := 0; x < bounds.Dx(); x++ {
			p := color.NRGBA64Model.Convert(original.At(x+bounds.Min.X, y+bounds.Min.Y))
			q := color.NRGBA64Model.Convert(rendered.At(x+rendered.Bounds().Min.X, y+rendered.Bounds().Min.Y))
			if p != q {
				differences++
			}
		}
	}
	fmt.Printf("%d×%d, 차이 %d 픽셀\n", bounds.Dx(), bounds.Dy(), differences)
	if differences > 0 {
		return 1
	}
	return 0
}

func main() {
	os.Exit(run(os.Args[1:]))
}

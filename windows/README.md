# 윈도우 프로그램

`index.html`과 supabase-js(2.120.0)를 실행 파일 안에 넣고, 127.0.0.1:17123에서 띄운 뒤 엣지·크롬 앱 창으로 엽니다.

빌드 (web/ 폴더에 index.html과 supabase.js가 있어야 함):

    GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "-H windowsgui -s -w" -o 중대상벌점.exe .

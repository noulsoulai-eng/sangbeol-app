# 안드로이드 앱

WebView 하나로 `index.html`을 띄우는 앱입니다. 파일은 앱 안(assets)에 들어 있고 `https://appassets.androidplatform.net/`로 엽니다. 권한은 인터넷만 씁니다.

빌드: smali(2.5.2)로 classes.dex를 만들고 `build_apk.py`가 매니페스트·리소스·서명(v2)을 직접 만듭니다. 서명 키는 이 저장소에 넣지 않습니다. 업데이트할 때는 같은 키로 서명해야 기존 앱 위에 설치됩니다.

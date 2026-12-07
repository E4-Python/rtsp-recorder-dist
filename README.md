# rtsp-recorder

rtsp-recorder 의 공개 배포 저장소입니다. 소스는 비공개이고, 이 저장소에는 배포 파일(Release 첨부)만 있습니다.

## 설치

### Linux

```bash
curl -fsSL https://github.com/E4-Python/rtsp-recorder-dist/releases/latest/download/install.sh | bash
```

### Windows (PowerShell)

```powershell
iwr https://github.com/E4-Python/rtsp-recorder-dist/releases/latest/download/install.ps1 -OutFile $env:TEMP\rtsp-recorder-install.ps1 -UseBasicParsing; if ($?) { powershell -ExecutionPolicy Bypass -File $env:TEMP\rtsp-recorder-install.ps1 }
```

`;` 만 쓰면 받기가 실패해도 옛 파일이 실행되므로 `if ($?)` 로 묶었습니다.
옛 Windows(PowerShell 5.1 이하)에서 받기가 TLS 오류로 실패하면 명령 앞에 아래 한 줄을 붙입니다.

```powershell
[Net.ServicePointManager]::SecurityProtocol = 'Tls12';
```

## 지원 플랫폼

Linux(x86_64)·Windows(x86_64). 정확한 요구 조건은 Release 의 wheel 파일 이름 태그를 따릅니다.

## 안내

- 소스는 비공개입니다. 이 저장소는 배포 파일만 올리며 이슈·위키는 쓰지 않습니다.
- 배포 파일은 자동으로 올라오므로 이 저장소에 직접 커밋하지 마세요.
- MIT 라이선스(배포된 wheel·설치 스크립트 대상, [LICENSE](LICENSE)). 소스 저장소는 비공개입니다.

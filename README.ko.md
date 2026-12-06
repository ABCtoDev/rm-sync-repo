# remarkable-nas-sync

[English](README.md)

클라우드 계정 없이 reMarkable 태블릿과 내 NAS의 폴더를 양방향으로 맞춰 줍니다.
NAS 폴더에 PDF나 EPUB을 넣으면 몇 초 안에 태블릿 라이브러리에 나타나고, 재시작은
필요 없습니다. 문서에 필기하고 닫으면 약 1분 뒤 NAS에 있는 그 PDF가, 같은 경로에서,
태블릿이 직접 렌더링한 필기가 입혀진 파일로 바뀝니다. 태블릿에서 문서를 삭제·이동·
이름 변경하면 NAS도 따라오며, 휴지통이 있어 실수로 잃어버리는 일이 없습니다. 전송은
평범한 Syncthing이 맡고, 나머지 로직은 태블릿에서 도는 몇 개의 POSIX 셸·awk
스크립트입니다.

**다른 방법과 비교:** 공식 클라우드는 계정이 필요하고 문서를 남의 서버로 보냅니다.
rmfakecloud는 그 서버를 직접 띄워 계속 운영해야 합니다. 이 프로젝트는 클라우드 계정이
필요 없고, 서버에서 돌릴 것은 Syncthing 하나뿐이며, 필기는 별도 내보내기가 아니라
NAS에 이미 있는 그 PDF에 입혀집니다.

## 준비물

- root로 SSH 접속이 되는 reMarkable (Paper Pro는 개발자 모드 필요, 비밀번호는
  설정 → 도움말 → 정보 → 저작권 및 라이선스에 표시).
  **reMarkable Paper Pro, 펌웨어 3.29.0.153에서만 테스트했습니다.**
  [한계](#한계와-알려진-문제) 참고.
- Syncthing을 돌릴 수 있는 NAS 또는 항상 켜져 있는 기기
  ([nas/README.md](nas/README.md): NAS 자체 Syncthing 패키지, 일반 Linux 설치,
  Mac·Windows 기기, 또는 Docker).
- 설치를 실행할 `ssh`, `tar`가 있는 PC (Linux, macOS, Windows의 Git Bash / WSL).
- Syncthing 바이너리용으로 `/home/root` 아래 약 40 MB 여유 공간.

xovi, AppLoad, toltec 등 태블릿 모드는 필요 없습니다.

## 5분 설치

1. **NAS:** Syncthing을 설치하고(NAS 자체 패키지가 있으면 그것, 없으면
   [nas/README.md](nas/README.md) 참고) 비어 있거나
   기존의 폴더를 지정합니다. GUI 비밀번호를 설정하세요.
2. **태블릿:** PC에서 이 저장소를 받은 위치에서:

   ```sh
   ./remote-install.sh root@<태블릿-주소>
   # 같은 단계에서 페어링하려면 --nas-device <NAS-기기-ID> 추가
   ```

   트리를 태블릿에 복사하고 그곳에서 `install.sh`를 실행합니다. arm64용으로 버전이
   고정되고 체크섬이 검증된 Syncthing을 받아 별도 systemd 서비스로 설치하고, 동기화
   폴더를 만들고, 스크립트와 유닛을 설치한 뒤 태블릿의 **기기 ID**를 출력합니다.
   (태블릿에서 직접 root로 `sh install.sh`를 실행해도 같습니다.)
3. **페어링:** NAS UI에서 태블릿의 기기 ID를 추가하고, 폴더 ID `remarkable`,
   유형 **보내기 및 받기(Send & Receive)**로 폴더를 추가해 태블릿과 공유합니다.
   `--nas-device`를 주지 않았다면 태블릿 UI에서 NAS를 수락합니다:

   ```sh
   ssh -L 8384:127.0.0.1:8384 root@<태블릿-주소>
   # PC 브라우저에서 https://127.0.0.1:8384
   ```

4. NAS 폴더에 PDF를 하나 복사합니다. 태블릿에 나타납니다.

태블릿에 이미 PDF가 있다면 `/home/root/rm-nas-import/rmnas.sh migrate`가 한 번
라이브러리 경로 그대로 동기화 폴더에 넣어 줍니다(하드링크라 태블릿 공간을 더 쓰지
않음). 거기서 NAS로 갑니다.

NAS별 자세한 방법: [nas/README.md](nas/README.md).

## 언제 무엇이 일어나나

| 이렇게 하면 | 어디서 | 일어나는 일 | 언제 |
|---|---|---|---|
| PDF/EPUB 추가 | NAS | 태블릿 라이브러리의 같은 폴더에 나타남 | **즉시** (Syncthing이 전달한 뒤 몇 초) |
| 태블릿에 아직 없는 폴더 안에 PDF/EPUB 추가 | NAS | 폴더는 xochitl 저장소에 직접 만들어지므로 폴더(그리고 새 폴더로의 실시간 업로드가 거부되면 문서도)가 나중에 나타남 | **태블릿이 다음에 잠들 때** |
| 문서에 필기하고 닫기 | 태블릿 | NAS의 같은 경로 PDF에 필기가 입혀짐 | 필기가 멈추고 **약 1분 뒤** |
| 노트북을 만들어 필기 | 태블릿 | NAS에 `<경로>.pdf`로 내보내짐 | 필기가 멈추고 약 1분 뒤 |
| 문서를 휴지통으로 | 태블릿 | NAS 파일이 `.rmnas-trash/`로 이동 | **즉시** |
| 휴지통에서 복원 | 태블릿 | NAS 파일이 원래 자리로 | 즉시 |
| 영구 삭제 | 태블릿 | `.rmnas-trash/`의 사본 삭제 | 즉시 |
| 문서 이동·이름 변경 | 태블릿 | NAS 파일이 새 경로로 이동, 빈 폴더 정리, 이름 충돌 시 ` (abcd)` 붙음 | 즉시 |
| 파일 삭제 | NAS | 기본값으로는 태블릿에 **적용 안 됨**. 기록되고 그 문서의 필기는 더 이상 내보내지 않음 | 해당 없음 |
| 파일 이름 변경 | NAS | 삭제+생성으로 도착: 문서가 하나 더 생김 | 즉시 |
| xochitl 저장소에 직접 써야 했던 변경 (대체 경로 가져오기, `APPLY_NAS_DELETES=1`일 때의 NAS 삭제) | 태블릿 | 화면에 반영 | **태블릿이 다음에 잠들 때** |

저장소 변경을 보이게 하는 재시작은 태블릿이 잠드는 순간, 잠금 화면 뒤에서만
일어납니다. 필기를 멈췄다는 이유만으로는 절대 재시작하지 않습니다. 읽고 있는
노트북이 닫히는 것이 파일 목록이 조금 늦는 것보다 나쁘기 때문입니다.

Paper Pro에서 측정한 비용: 삭제 패스는 변경이 없을 때 0.04초, 있을 때 0.38초.
내보내기 패스는 유휴 시 0.06초, 필기가 바뀐 문서 하나에 0.45초, 부팅 후 전체 패스
5.2초. 모든 타이머는 `WakeSystem=no`라서 잠든 태블릿을 깨우지 않습니다.

## 설정

모든 설정은 설치 디렉터리(`/home/root/rm-nas-import`)의 `config.sh`에 있습니다.
이 파일은 고치지 말고, 같은 곳의 `config.local`에 덮어쓸 값을 `이름=값` 형태로
적으세요. 설치 스크립트는 `config.local`을 건드리지 않습니다.

| 설정 | 기본값 | 의미 |
|---|---|---|
| `BASE` | `/home/root/rm-nas-import` | 스크립트, 상태, 로그 |
| `WATCH` | `/home/root/shared-reMarkable` | 동기화 폴더 |
| `STORE` | `/home/root/.local/share/remarkable/xochitl` | xochitl 문서 저장소 |
| `XO_HOST` | `10.11.99.1` | xochitl 웹 인터페이스 (펌웨어가 정한 고정 주소) |
| `SETTLE` | `1` | 내보내기 전 필기가 멈춰 있어야 하는 분 |
| `APPLY_NAS_DELETES` | `0` | `1`이면 NAS에서 지운 파일의 문서를 태블릿 휴지통으로 (다음 잠들 때 반영) |
| `MAX_DEL` | `5` | 한 패스에서 이보다 많이 삭제하려 하면 거부 |
| `MAX_TRASH` | `50` | 한 패스에서 이보다 많이 휴지통으로 옮기려 하면 거부 |
| `MAX_MOVE` | `100` | 한 패스에서 이보다 많이 이동·이름 변경하려 하면 거부 |
| `MIN_DOCS` | `50` | 저장소 문서가 이보다 적으면 "읽을 수 없음"으로 보고 삭제 거부. 라이브러리가 작으면 설치 스크립트가 `config.local`에서 낮춤 |
| `ST_HOME` | `/home/root/.config/syncthing` | Syncthing 설정 디렉터리 |
| `ST_API` | `https://127.0.0.1:8384` | Syncthing REST API |

`BASE`, `WATCH`, `STORE`를 바꿨다면 설치 스크립트를 다시 실행해 systemd 유닛을
새로 쓰게 하세요.

거부된 패스는 하려던 일을 `/home/root/rm-nas-import/needs-review.txt`에 적고
아무것도 바꾸지 않습니다. 확인한 뒤 적용하려면:
`/home/root/rm-nas-import/deletes.sh --force`.

## 한계와 알려진 문제

- **기기 하나, 펌웨어 하나에서만 테스트:** reMarkable Paper Pro, 펌웨어
  3.29.0.153. 다른 것은 시도하지 않았습니다. reMarkable 2나 Paper Pro Move에서
  될 수도 있지만 검증되지 않았습니다.
- **xochitl 웹 인터페이스는 이 프로젝트가 아니라 펌웨어가 제공하며** 문서화된
  API가 아닙니다. 업데이트로 바뀔 수 있습니다. 가져오기는 저장소 직접 쓰기로
  대체되지만(잠들 때 반영), **필기 내보내기에는 대체 경로가 없습니다**. 인터페이스가
  사라지면 로그에 `renderer is not listening`이 찍히고 아무것도 내보내지 않습니다.
- **NAS에서 한 이름 변경은 삭제+생성으로 도착합니다.** 태블릿에 문서가 하나 더
  생기고, 예전 문서는 남으므로(NAS 삭제는 적용되지 않음) 태블릿에서 직접 지워야 합니다.
- **태블릿에서 만든 빈 폴더는 NAS에 나타나지 않습니다.** 안에 문서가 생기면 나타납니다.
- **NAS에서 삭제한 파일은 태블릿에 남습니다.** `APPLY_NAS_DELETES=1`로 바꾸지 않는
  한 그렇습니다. xochitl을 재시작하지 않고는 문서를 화면에서 내릴 방법이 없기 때문입니다.
- **펌웨어 업데이트는 `/etc`를 지우고,** 그와 함께 이 프로젝트가 설치한 systemd
  유닛도 모두 사라집니다. 업데이트 후 `/home/root/rm-nas-import/reinstall.sh`(또는
  설치 스크립트)를 다시 실행하세요. 문서, 동기화 폴더, Syncthing 설정, `/home/root`
  아래의 스크립트 상태는 남습니다.
- 라이브러리에 추가되는 것은 PDF와 EPUB뿐입니다. 다른 파일은 동기화만 됩니다.

## 제거

```sh
ssh root@<태블릿-주소> sh /home/root/rm-nas-import/uninstall.sh
```

모든 유닛과 Syncthing을 멈추고 비활성화한 뒤 유닛 파일을 지웁니다. 다음은 남기며
위치를 알려 줍니다: 태블릿 라이브러리의 문서, 동기화 폴더
`/home/root/shared-reMarkable`, `/home/root/rm-nas-import`의 로그와 상태,
Syncthing 바이너리와 설정. 필요 없으면 직접 지우세요. NAS에서는 아무것도 지우지 않습니다.

## 동작 원리

요약: Syncthing이 파일을 옮기고, `rmnas.sh`가 새 파일을 xochitl 자체 업로드
엔드포인트로 등록하고, `export.sh`가 xochitl에게 필기가 들어간 문서를 렌더링하게 해
동기화된 PDF 위에 덮어쓰고, `deletes.sh`가 라이브러리와 동기화 폴더를 awk 한 번으로
비교해 휴지통·복원·영구 삭제·이동·이름 변경을 반영하고, `watch.sh`가 Syncthing 이벤트
스트림을 듣습니다. 재시작이 필요하면 기기가 잠드는 순간에 합니다.

자세한 내용과 이유: [docs/how-it-works.md](docs/how-it-works.md) (영문).
동기화가 안 될 때: [docs/troubleshooting.md](docs/troubleshooting.md) (영문).

## 크레딧

- 모든 전송은 [Syncthing](https://syncthing.net/)이 합니다.
- 업로드와 렌더링은 reMarkable의 xochitl 웹 인터페이스가 합니다.
- 문서 저장소 형식을 정리해 준 reMarkable 커뮤니티의 문서들.

MIT 라이선스. [LICENSE](LICENSE) 참고.

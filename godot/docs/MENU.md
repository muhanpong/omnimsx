# 메뉴 구성

앱의 메뉴는 `app/data/menu.json` 하나로 정합니다. 어떤 항목이 어느 화면에, 어떤 순서와 이름과 묶음으로 있는지가 이 파일이고, 항목이 하는 일은 `app/scripts/menu_items.gd`의 코드입니다. 앱은 이 파일대로 메뉴를 그립니다 (`app/scripts/menu.gd`).

## 메뉴를 바꾸기 전에

1. [menu-map.md](menu-map.md)에서 그 항목이 원래 openMSX 메뉴의 어디에 있는지 봅니다.
2. 원래 자리에 둡니다. 다르게 둘 때는 `origin`에 이유를 적고 (`"원래 자리 | 이유"`), PR에도 적습니다.
3. `app/data/menu.json`을 고치고 `scripts/mk_menu_map.py`를 돌립니다.
4. 새 기능은 `menu_items.gd`에 이름을 만들고 파일에 자리를 줍니다.

`OMNIMSX_TOUR=map` (`scripts/map_tour.gd`, CI에서도 돎)은 이럴 때 실패합니다: 모르는 항목, 어디에도 없는 기능이나 설정, 두 화면에 있는 항목, 갈 수 없는 화면, `origin`이 없는 항목. 자리가 알맞은지는 시험이 알 수 없으니 사람이 지도를 보고 정합니다.

## 파일

```json
{
	"omnimsx_menu": 1,
	"hidden": ["page:videos"],
	"pages": {
		"screen": {"title": "화면", "icon": "monitor", "items": [
			"setting:gamma",
			"# 그림",
			{"id": "screen.effect", "text": "효과"},
			{"style": "places", "items": ["page:sound"]}
		], "related": ["page:machine"]}
	}
}
```

| 쓰는 것 | 뜻 |
| --- | --- |
| `"screen.effect"` | 앱의 기능 |
| `"page:sound"` | 그 화면으로 가는 버튼 |
| `"setting:gamma"` | openMSX 설정. 어느 화면에나 둘 수 있습니다. 없는 기종에서는 보이지 않습니다 |
| `"# 글"` | 작은 제목. 아래에 보일 것이 없으면 함께 숨습니다 |
| `{"note": "글"}` | 설명 한 줄 |
| `{"id", "text", "icon", "sub", "now", "when"}` | 이름, 그림(`app/icons`), 설명을 바꾼 항목. `now`는 관련 줄에 지금 값도 보임 |
| `{"style": "tiles" 또는 "places", "items"}` | 큰 버튼 또는 작은 칸의 묶음 |
| `related` | 화면 아래 "관련" 줄 |
| `title-library` | 라이브러리에서 열 때의 다른 제목 |
| `hidden` | 숨길 항목 (사용자 파일) |
| `origin` | 원래 openMSX의 자리 (앱에 든 파일에만) |

`when`은 `game`, `library`, `touch`, `computer`, `wide`, `tall`, `real-machines` 가운데 하나나 여럿이고, 모두 맞을 때만 보입니다.
새 화면은 `pages`에 새 이름으로 만들고 `page:이름`으로 잇습니다. `items`가 없는 화면은 내용을 앱이 만듭니다.

## 사용자의 메뉴 구성

정보 › 메뉴 구성과 게임 메뉴 › 고급 › 메뉴 구성에서 지금 메뉴를 사용자 폴더의 `menu/menu-날짜.json`으로 저장하고, 고친 파일을 불러옵니다. 다른 설정은 바뀌지 않고, 쓰는 구성의 사본은 앱 데이터 `ui/menu.json`에 있습니다.

- 적지 않은 화면은 기본 구성을 씁니다. 바꿀 화면만 적어도 됩니다.
- 빠진 항목은 원래 화면의 끝에 다시 나타납니다. 그래서 앱에 새 기능이 생겨도 잃지 않습니다. 없애려면 `hidden`에 적습니다.
- 모르는 항목은 빼고 알려 줍니다. JSON이 틀리면 줄 번호를 알려 주고 메뉴는 그대로 둡니다.
- 계속하기, 나가기, 메뉴 구성, 게임 목록, 폴더 연결, 게임 시작은 숨길 수 없습니다 (`Menu.KEPT`).
- 밖에서 받은 파일은 바로 쓰지 않고 불러올지 묻습니다.

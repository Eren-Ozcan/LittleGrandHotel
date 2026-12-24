extends Node
## Little Grand Hotel — çekirdek simülasyon v2 (MVP).
## UI'dan bağımsızdır; headless test edilebilir (tests/sim_check.gd).
## Tüm denge değerleri data/economy.json'dan, görevler data/quests.json'dan gelir.

signal state_changed
signal quest_completed(quest: Dictionary)
signal achievement_unlocked(achievement: Dictionary)
signal leveled_up(new_level: int)

const SAVE_PATH := "user://save.json"
const SAVE_VERSION := 17
## Göçle yükseltilebilen en eski kayıt sürümü
const MIN_SAVE_VERSION := 2
## v11 öncesi (sabit "N kat × 4 slot" ızgarası) her katın açık genişliği —
## göç formülünde ve yeni katların varsayılan ücretsiz genişliğinde kullanılır.
const DEFAULT_FLOOR_OPEN_WIDTH := 4
const ECO_PATH := "res://data/economy.json"
const QUESTS_PATH := "res://data/quests.json"
const ACHIEVEMENTS_PATH := "res://data/achievements.json"
const AUTOSAVE_INTERVAL := 30.0
## coins/gems/xp gibi ekonomi alanları için üst sınır — bunun üzerindeki
## değerler (ör. int64'ü taşıran bir kayıt kodu) meşru oyun ilerlemesiyle asla
## oluşmaz; kabul edilirse int() dönüşümü taşıp negatife sarabilir.
const MAX_SAFE_ECONOMY_VALUE := 1_000_000_000_000_000.0
## simulate_to() bu eşiği aşan bir sıçrama (gap) gördüğünde bunu "arka planda
## geçen süre" sayar (tam verim); ön plan kare-kare ilerlemesi hep bunun
## altında kalır. Mevcut testlerin en büyük ön-plan-eşdeğeri sıçraması 20.5s,
## en küçük gerçek arka plan senaryosu 240s — 60s ikisinin arasında güvenli.
const BACKGROUND_CATCHUP_THRESHOLD_SECONDS := 60.0

var eco: Dictionary = {}
var quests: Array = []
var achievements: Array = []

var coins: int = 0
var gems: int = 0
var xp: int = 0
var floors: int = 2
## Serbest blok yerleşimi (v11): her kat için açık (satın alınmış) blok
## genişliği, 0-indexed dizi — floor_blocks[i] = i+1. kat. Bloklar her katta
## hep soldan sağa bitişik açılır (delik/asılı oda yok — bilinçli sadeleştirme).
var floor_blocks: Array = []
var _next_room_id: int = 0
var rooms: Array = []
# {"id":String, "type":String, "floor":int, "col":int, "w":int, "items":Array,
#  "base":{"wallpaper":String,"floor":String,"bed":String?}, "dirty":bool,
#  "clean_left":float, "dirty_hours":float}
var shift_end_unix: float = 0.0
var pending_income: float = 0.0
var last_sim_unix: float = 0.0

# Görev ilerlemesi
var quest_index: int = 0
var stat_shifts: int = 0
var stat_collects: int = 0
var stat_collected_total: int = 0
var stat_cleans: int = 0

## Vardiya geçmişi (İstatistik ekranı): {"hours", "cost", "at"} — son 20 kayıt
var shift_history: Array = []

## Açılmış başarım id'leri (kalıcı, tek seferlik ödüller).
var unlocked_achievements: Array = []

## Prestij: devretme sayısı. new_game() ile sıfırlanmaz — kalıcıdır.
var prestige_level: int = 0

## Kazanılmış yıldız (cırcır tabanı, bkz. star_rating). new_game() ile
## sıfırlanır — devir sonrası otel yine 1 yıldızdan başlar.
var star_earned: int = 1

## Prestij puanı: gelir çarpanını taşıyan asıl değer. Devretme sayısından
## ayrıdır çünkü ödül artık "kaç kez devrettin" değil "o turda ne kazandın"
## ile ölçülüyor (bkz. prestige_points_for). Kalıcı.
var prestige_points: int = 0

## Personel kalitesi kademesi: coin ile alınan, sıradan bir oda/eşya gibi
## new_game() ile sıfırlanan (prestij gibi KALICI DEĞİL) bir yükseltme.
## Vardiya maliyetini düşürür, saatlik geliri artırır — geç oyunda marj
## sıkışmasını "daha çok bekle" yerine aktif bir yatırım kararına çevirir.
var staff_tier: int = 0

## Ödüllü reklam sonrası geçici gelir artışı (Faz 5). new_game() ile
## sıfırlanır — gerçek zamana bağlı, kalıcı bir ilerleme değildir.
var boost_end_unix: float = 0.0
var boost_mult: float = 1.0

## IAP (Faz 5): gerçek para karşılığı satın alınan kalıcı haklar. prestij_level
## gibi new_game()/reset_game() ile SİLİNMEZ — gerçek bir satın alma, oyuncunun
## ilerleme kaydını sıfırlamasıyla kaybolmamalı (mağaza tarafında da bir kaydı
## yok, bu yüzden yerel kayıt tek doğruluk kaynağı).
var remove_ads: bool = false
var permanent_income_mult: float = 1.0

## Oyuncunun kişiselleştirdiği otel adı — kişisel tercih (sound_on/music_on
## gibi) sayıldığı için new_game()/reset_game() tarafından silinmez.
var hotel_name: String = "Little Grand Hotel"

## Açılış tutorial'ı gösterildi mi (yalnızca yepyeni bir kayıtta false başlar —
## bkz. main.gd _maybe_show_tutorial). Eski kayıtlar göçte true alır.
var tutorial_seen: bool = false

## Uygulama açılışında sen-yokken kazanılan gelir (UI popup için; UI okur ve sıfırlar).
var offline_earned: int = 0

## Aynı popup için: uzak kalınan GERÇEK süre (saniye). Kazancın kendisi
## offline_cap_hours ile sınırlı, bu değer sınırsız — modal "ne kadar süre" ile
## "ne kadar kazanç" arasındaki farkı (tavan) anlatabilsin diye.
var offline_seconds: float = 0.0

## Oyun içi zaman ölçeği. Canlı oynanışta her zaman 60.0 (1 gerçek dakika =
## 1 oyun saati, kullanıcı isteği — eskiden oyuncunun seçtiği bir ×1/×60/×3600
## hız düğmesi vardı, artık sabit) — bkz. new_game()/_load_from_dict() sonunda
## zorlanışı. Testler (sim_check.gd/balance_report.gd) hızlı simülasyon için
## bunu new_game() sonrası elle değiştirebilir (ör. 1.0 = gerçek zaman,
## 3600.0 = 1 sn : 1 oyun-saati).
var time_scale: float = 1.0

## Ayarlar (kayda dahil)
var sound_on: bool = true
var music_on: bool = true

## Arayüz dili. Boş dize = cihazın dilini kullan (Godot'un varsayılan
## davranışı); "en"/"tr" gibi bir değer oyuncunun Ayarlar'dan yaptığı açık
## seçimdir ve cihaz dilini ezer. `apply_language()` uygular.
var language: String = ""

## `apply_language()` cihaz dilini bir kez buraya saklar: set_locale çağrıldıktan
## sonra motordan geri okunamıyor, ama "Sistem" seçeneğine dönebilmek gerekiyor.
var _system_locale: String = ""

## Oyunun sunduğu diller: kod + o dildeki kendi adı (dil seçicide bir oyuncu
## yanlış dile düşse bile kendi dilini tanıyabilsin diye yerel adlar).
const LANGUAGES := [
	{"code": "", "name": "System"},
	{"code": "en", "name": "English"},
	{"code": "tr", "name": "Türkçe"},
]

## Otomatik vardiya yenileme: satın alınan tüketilebilir bir "saat hakkı"
## (bkz. buy_auto_renew). Bir vardiya bitince, hakkı > 0 ve coin yetiyorsa
## oyuncu geri dönmeden aynı süreyle otomatik olarak yeni bir vardiya başlar
## ve yenilenen saat kadar hak bankadan düşer (coin maliyeti ayrıca, normal
## vardiya fiyatıyla aynı şekilde alınır). Modern boşta-bekleme (idle)
## oyunlarında beklenen "uzaktayken de üretim sürer" hissini korur — ama artık
## ücretsiz bir aç/kapa değil, tek seferde en fazla 24 saatlik satın alınan bir
## kolaylık (kullanıcı isteği: "çok ucuz olmasın"). İlk vardiyayı elle
## başlatmak hâlâ gerekir (last_shift_hours == 0 iken devre dışı).
var auto_renew_hours_left: float = 0.0
var last_shift_hours: int = 0

## Bu oturumda (son state_changed'den bu yana) otomatik yenilenen vardiya
## sayısı ve harcanan coin — "Hoş geldin" popup'ında şeffaflık için.
var auto_renew_count: int = 0
var auto_renew_spent: int = 0

## Günlük giriş serisi: modern mobil oyunlarda en standart tutundurma
## mekaniği. last_daily_claim_day: en son ödül alınan gün indeksi
## (-1 = hiç alınmadı). Sunucusuz, tamamen cihaz saatinden türer.
var daily_streak: int = 0
var last_daily_claim_day: int = -1

## Uyuyan misafiri dürtme (gizli müfettiş) günlük sayacı — Hotel City'deki
## "poke sleeping guests" mekaniği. Gün değişince sayaç sıfırlanır.
var poke_day: int = -1
var poke_count: int = 0

## Kaçan misafiri yakalamanın en son gerçekleştiği an (gerçek unix saniye).
## catch_guest() aralığı yalnızca UI'daki doğuş zamanlayıcısına (25 sn)
## güvenmesin diye — UI atlanıp fonksiyon doğrudan/hızlı çağrılırsa bile bu
## sınır oyun mantığı tarafında da uygulanır (savunma derinliği).
var last_catch_unix: float = 0.0

var _autosave_acc := 0.0
## Set by the marketing capture tool (tests/showcase.gd): Game then holds a fake
## hotel, so save_game() must never write it over the developer's real save.
var capture_mode := false
var _rooms_changed_in_sim := false


func _ready() -> void:
	eco = load_json(ECO_PATH)
	quests = load_json(QUESTS_PATH).get("quests", [])
	achievements = load_json(ACHIEVEMENTS_PATH).get("achievements", [])
	if not load_game():
		new_game()
	# The web demo build (custom feature "demo") starts in English whatever the
	# browser reports, so a shared link reads the same for everyone. The player
	# can still switch language in Settings; that choice is stored and wins.
	if language == "" and OS.has_feature("demo"):
		language = "en"
	# Yeni oyunda da (load_game içinde çağrılmadığı için) dil uygulanmalı;
	# ayrıca cihaz dilinin bir kez saklanmasını garanti eder.
	apply_language()


func _process(delta: float) -> void:
	simulate_to(now())
	_autosave_acc += delta
	if _autosave_acc >= AUTOSAVE_INTERVAL:
		_autosave_acc = 0.0
		save_game()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		if not eco.is_empty():
			save_game()


# --- Kuruluş -----------------------------------------------------------

func now() -> float:
	return Time.get_unix_time_from_system()


## Sunucusuz "haftalık etkinlik" için deterministik hafta indeksi: her yerde
## (ve her cihazda) aynı anda aynı sayıyı üretir, yalnızca takvimden türer.
func current_week_index() -> int:
	return int(now() / (7.0 * 86400.0))


## Günlük giriş serisi için gün indeksi (haftalık temayla aynı yöntem).
func daily_day_index() -> int:
	return int(now() / 86400.0)


func daily_reward_available() -> bool:
	return last_daily_claim_day != daily_day_index()


## Şu an talep edilirse seri kaçıncı güne çıkar (henüz durumu değiştirmez).
## Bir gün atlanırsa seri 1'e sıfırlanır; art arda gelinirse +1 uzar.
func daily_next_streak() -> int:
	var di := daily_day_index()
	if last_daily_claim_day == di - 1:
		return daily_streak + 1
	return 1


## Günlük ödülü talep eder ve verilen ödül dict'ini döner; bugün zaten
## alınmışsa veya ödül tablosu boşsa boş dict döner (yan etkisiz).
func claim_daily_reward() -> Dictionary:
	if not daily_reward_available():
		return {}
	var cycle: Array = eco.get("daily_rewards", [])
	if cycle.is_empty():
		return {}
	daily_streak = daily_next_streak()
	last_daily_claim_day = daily_day_index()
	var reward: Dictionary = cycle[(daily_streak - 1) % cycle.size()]
	coins += int(reward.get("coins", 0))
	gems += int(reward.get("gems", 0))
	state_changed.emit()
	Analytics.track("daily_reward_claim", {"streak": daily_streak})
	return reward


func load_json(path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func new_game() -> void:
	coins = int(eco.start.coins)
	gems = int(eco.start.gems)
	xp = 0
	floors = int(eco.building.start_floors)
	floor_blocks = []
	for _i in floors:
		floor_blocks.append(DEFAULT_FLOOR_OPEN_WIDTH)
	_next_room_id = 0
	rooms = [make_room("standard", 1, 0), make_room("standard", 1, 1)]
	shift_end_unix = 0.0
	pending_income = 0.0
	last_sim_unix = now()
	quest_index = 0
	stat_shifts = 0
	stat_collects = 0
	stat_collected_total = 0
	stat_cleans = 0
	shift_history = []
	unlocked_achievements = []
	last_shift_hours = 0
	auto_renew_count = 0
	auto_renew_spent = 0
	auto_renew_hours_left = 0.0
	time_scale = 60.0
	daily_streak = 0
	last_daily_claim_day = -1
	poke_day = -1
	poke_count = 0
	last_catch_unix = 0.0
	offline_earned = 0
	offline_seconds = 0.0
	staff_tier = 0
	star_earned = 1
	boost_end_unix = 0.0
	boost_mult = 1.0
	tutorial_seen = false
	state_changed.emit()


## Tanınmayan bir oda tipi için dönen güvenli tanım. Eskiden burada boş bir
## sözlük dönüyordu ve okuyucuların yarısı alanlara NOKTA ile eriştiği için
## (`room_def(r.type).category`) bozuk bir kayıt on iki ayrı yerde çalışma
## zamanı hatası veriyordu — üstelik bunların bir kısmı _load_from_dict'in
## sonundaki başarım kontrolünden, yani oyun durumu değiştikten SONRA geliyordu.
## Tek bir güvenli varsayılan, o çağrı noktalarının hepsini birden kapatır:
## bilinmeyen tip artık gelir üretmeyen, hiçbir kategoriye girmeyen, bedava ve
## 1 hücrelik bir odadır. "Bu tip gerçekten var mı" sorusunun cevabı artık
## `is_empty()` değil `has_room_type()` (bkz. orası).
const UNKNOWN_ROOM_DEF := {
	"name": "", "category": "", "base_income": 0, "price": 0,
	"unlock_level": 9999, "stay_hours": 0, "footprint_w": 1,
}


func room_def(type: String) -> Dictionary:
	return eco.room_types.get(type, UNKNOWN_ROOM_DEF)


## Oyunun GERÇEKTEN tanıdığı bir oda tipi mi. Satın alma/yerleştirme yolları
## bunu sorar; okuma yolları sormaz, çünkü onlar için UNKNOWN_ROOM_DEF zaten
## zararsız bir sonuç veriyor.
func has_room_type(type: String) -> bool:
	return eco.room_types.has(type)


func room_footprint(type: String) -> int:
	return int(room_def(type).get("footprint_w", 1))


func _new_room_id() -> String:
	_next_room_id += 1
	return "r%d" % _next_room_id


## floor_i/col: serbest yerleşimdeki konum (1-indexed kat, 0-indexed sütun).
## Eski `make_room(type)` çağrıları (testler vb.) floor_i/col vermeden hâlâ
## çalışır — konum sonradan `place_room`/migrasyon tarafından atanır.
func make_room(type: String, floor_i: int = 0, col: int = 0) -> Dictionary:
	var d := room_def(type)
	var base := {"wallpaper": "wallpaper_default", "floor": "floor_default"}
	if String(d.get("category", "")) == "guest":
		base["bed"] = "bed_basic"
	return {
		"id": _new_room_id(),
		"type": type,
		"floor": floor_i, "col": col, "w": room_footprint(type),
		"items": [],
		"base": base,
		"dirty": false,
		"clean_left": float(d.get("stay_hours", 0)),
		"dirty_hours": 0.0,
	}


# --- Bina: serbest blok yerleşimi ---------------------------------------

## Bir katın açık (satın alınmış) blok genişliği; kat henüz yoksa 0.
func floor_open_width(floor_i: int) -> int:
	if floor_i < 1 or floor_i > floor_blocks.size():
		return 0
	return int(floor_blocks[floor_i - 1])


## floor_i'de en az bir oda var mı (kat sırası kontrolü için: bkz. _room_fits).
func _floor_has_room(floor_i: int) -> bool:
	for r in rooms:
		if int(r.floor) == floor_i:
			return true
	return false


## Toplam açık blok sayısı — eski "max_slots" (oda sayısı kapasitesi) yerine
## artık toplam blok kapasitesi; footprint'i büyük odalar birden fazla blok
## tüketir. Varsayılan (DEFAULT_FLOOR_OPEN_WIDTH) genişlik her yeni katla
## ücretsiz gelir — eski dengeyle (floors × 4) birebir aynı başlangıç değeri.
func max_slots() -> int:
	var total := 0
	for w in floor_blocks:
		total += int(w)
	return total


## Bir odanın (type) belirtilen kat/sütuna SIĞIP SIĞMADIĞI — fiyat/seviye
## kontrolü YOK, yalnızca geometri (açık genişlik + diğer odalarla çakışma)
## + kat sırası (alt kat boşken üst kata oda konulamaz, bkz. _floor_has_room).
func _room_fits(type: String, floor_i: int, col: int) -> bool:
	var d := room_def(type)
	if not has_room_type(type) or floor_i < 1 or floor_i > floors:
		return false
	if floor_i > 1 and not _floor_has_room(floor_i - 1):
		return false
	var w := int(d.get("footprint_w", 1))
	if w <= 0 or col < 0 or col + w > floor_open_width(floor_i):
		return false
	for r in rooms:
		if int(r.floor) == floor_i:
			var rw := int(r.w)
			if col < int(r.col) + rw and int(r.col) < col + w:
				return false  # çakışma
	return true


func can_place_room(type: String, floor_i: int, col: int) -> bool:
	var d := room_def(type)
	if not has_room_type(type):
		return false
	return _room_fits(type, floor_i, col) \
		and level() >= int(d.unlock_level) \
		and coins - int(d.price) >= min_shift_reserve(1)


func place_room(type: String, floor_i: int, col: int) -> bool:
	if not can_place_room(type, floor_i, col):
		return false
	simulate_to(now())
	coins -= int(room_def(type).price)
	rooms.append(make_room(type, floor_i, col))
	_check_progress()
	state_changed.emit()
	return true


## Verilen oda tipi için sığan İLK boş hücreyi bulur (kat sonra sütun sırayla) —
## `buy_room` bunu "nereye koyacağını oyuncu seçmeden hızlı ekle" için kullanır.
func _find_open_slot(type: String) -> Vector2i:
	var w := room_footprint(type)
	for floor_i in range(1, floors + 1):
		var open_w := floor_open_width(floor_i)
		for col in range(0, maxi(0, open_w - w + 1)):
			if _room_fits(type, floor_i, col):
				return Vector2i(floor_i, col)
	return Vector2i(-1, -1)


func _room_index_by_id(id: String) -> int:
	for i in rooms.size():
		if String(rooms[i].get("id", "")) == id:
			return i
	return -1


func can_move_room_to(room_id: String, floor_i: int, col: int) -> bool:
	var idx := _room_index_by_id(room_id)
	if idx < 0:
		return false
	if int(rooms[idx].floor) == floor_i and int(rooms[idx].col) == col:
		return false  # zaten orada — anlamlı bir taşıma değil
	var type: String = rooms[idx].type
	var saved: Dictionary = rooms[idx]
	rooms.remove_at(idx)  # kendi eski yeriyle çakışma sayılmasın diye geçici çıkar
	var fits := _room_fits(type, floor_i, col)
	rooms.insert(idx, saved)
	return fits


## Odayı (id ile) yeni bir kat/sütuna taşır — eski `move_room(a,b)` array-swap
## mekaniğinin serbest-yerleşim karşılığı (bkz. plan, "Riskler").
func move_room_to(room_id: String, floor_i: int, col: int) -> bool:
	if not can_move_room_to(room_id, floor_i, col):
		return false
	var idx := _room_index_by_id(room_id)
	rooms[idx]["floor"] = floor_i
	rooms[idx]["col"] = col
	state_changed.emit()
	return true


## Bir kata yeni blok (sütun) ekleme fiyatı — katın DEFAULT genişliğin ne kadar
## ötesine geçtiğine göre artar (Hotel City "toplam blok" ekonomisi).
func block_price(floor_i: int) -> int:
	var extra := floor_open_width(floor_i) - DEFAULT_FLOOR_OPEN_WIDTH
	return int(float(eco.building.block_price) * pow(float(eco.building.block_price_mult), maxf(0.0, float(extra))))


func can_buy_block(floor_i: int) -> bool:
	return floor_i >= 1 and floor_i <= floor_blocks.size() \
		and floor_open_width(floor_i) < int(eco.building.grid_cols) \
		and coins >= block_price(floor_i)


func buy_block(floor_i: int) -> bool:
	if not can_buy_block(floor_i):
		return false
	simulate_to(now())
	coins -= block_price(floor_i)
	floor_blocks[floor_i - 1] = int(floor_blocks[floor_i - 1]) + 1
	state_changed.emit()
	Analytics.track("block_buy", {"floor": floor_i})
	return true


func floor_price() -> int:
	return int(float(eco.building.floor_price) * pow(float(eco.building.floor_mult), floors - int(eco.building.start_floors)))


func can_buy_floor() -> bool:
	return floors < int(eco.building.max_floors) and coins >= floor_price()


func buy_floor() -> bool:
	if not can_buy_floor():
		return false
	simulate_to(now())
	coins -= floor_price()
	floors += 1
	floor_blocks.append(DEFAULT_FLOOR_OPEN_WIDTH)
	_check_progress()
	state_changed.emit()
	Analytics.track("floor_buy")
	return true


# --- Oda puanı, kademe, yıldız (GDD §4.3–4.4) --------------------------

func item_def(item_id: String) -> Dictionary:
	for it in eco.items:
		if it.id == item_id:
			return it
	return {}


## Bir odanın stil puanı. Eşya kimlikleri okunurken DİZE olup olmadıkları tek
## tek denetlenir: bozuk bir kayıtta sayı/sözlük gelebiliyor ve `item_def`'in
## dize parametresine dönüşüm çalışma zamanı hatası veriyordu. Tanınmayan
## kimlik zaten 0 puan demek, o yüzden atlamak doğru davranış.
func room_score(room: Dictionary) -> int:
	var total := 0
	for item_id in room.get("items", []):
		if typeof(item_id) == TYPE_STRING:
			total += int(item_def(item_id).get("sp", 0))
	var base: Variant = room.get("base", {})
	if typeof(base) == TYPE_DICTIONARY:
		for slot in (base as Dictionary):
			var iid: Variant = (base as Dictionary)[slot]
			if typeof(iid) == TYPE_STRING:
				total += int(item_def(iid).get("sp", 0))
	return total


func room_tier(room: Dictionary) -> int:
	var score := room_score(room)
	var tier := 0
	for i in eco.tier_thresholds.size():
		if score >= int(eco.tier_thresholds[i]):
			tier = i
	return tier


func tier_name(tier: int) -> String:
	return eco.tier_names[tier]


func guest_rooms() -> Array:
	return rooms.filter(func(r): return room_def(r.type).category == "guest")


func has_type(type: String) -> bool:
	for r in rooms:
		if r.type == type:
			return true
	return false


func housekeeping_active() -> bool:
	return has_type("housekeeping")


func facility_diversity() -> int:
	var seen := {}
	for r in rooms:
		if room_def(r.type).category == "facility":
			seen[r.type] = true
	return seen.size()


func clean_fraction() -> float:
	var guests := guest_rooms()
	if guests.is_empty():
		return 1.0
	var clean := 0
	for r in guests:
		if not r.dirty:
			clean += 1
	return float(clean) / guests.size()


## Kademe ortalaması, EN DÜŞÜK kademeli birkaç oda hariç tutularak hesaplanır:
## "tadilattaki odalar puanı düşürmez". Düz ortalama, yeni bir oda inşa etmeyi
## doğrudan cezalandırıyordu — oyuncu genişledikçe yıldızı düşüyor, yani oyunun
## en görünür başarı göstergesi en temel eylemiyle çatışıyordu (simde 3
## yıldızdan 2'ye gerileme ölçüldü). Muafiyet oda sayısının %20'si ve en fazla
## 3 oda: birkaç boş oda affedilir, boş bir kule affedilmez.
func _tier_grace(count: int) -> int:
	return mini(3, int(floor(float(count) * 0.2)))


## Kazanılmış yıldız, düşmez: bir kez 4 yıldıza çıkan otel, yeni bir boş oda
## eklendi diye 3'e inmez. Ham puan kaçınılmaz olarak dalgalanıyor (inşa
## kaliteyi düşürür, dekor geri çıkarır) ve bu, simde yıldızın her session
## ileri geri oynaması olarak görünüyordu — oyuncu için "ceza" gibi okunan,
## kontrol edemediği bir titreme. Devirde (new_game) sıfırlanır.
func star_rating() -> int:
	return maxi(star_earned, _star_computed())


## Ham (anlık) yıldız puanı — cırcır uygulanmadan.
func _star_computed() -> int:
	# GDD §4.4: kademe + tesis çeşitliliği + hizmet (ağırlıklar star_weights)
	var guests := guest_rooms()
	var avg_tier := 0.0
	if not guests.is_empty():
		var tiers := []
		for r in guests:
			tiers.append(room_tier(r))
		tiers.sort()  # artan: en düşük kademeler başta
		var skip := _tier_grace(tiers.size())
		var counted := tiers.slice(skip)
		for t in counted:
			avg_tier += float(t)
		avg_tier /= float(counted.size())
		# TAM kademeye indir. Sürekli bir ortalama, eşiğin tam üstünde
		# gezinirken tek bir odanın değişmesiyle yıldızı ileri geri oynatıyordu
		# (simde 4<->5 titremesi ölçüldü). Ayrık değer bunu imkânsız kılar ve
		# hedefi de okunur hale getirir: "odaların %80'i Şık ise 4 yıldız".
		avg_tier = floor(avg_tier)
	var max_tier := maxf(1.0, float(eco.tier_names.size() - 1))
	var w: Dictionary = eco.star_weights
	var score := float(w.tier) * (avg_tier / max_tier) \
		+ float(w.diversity) * (minf(facility_diversity(), 5.0) / 5.0) \
		+ float(w.clean) * clean_fraction()
	# Eşik listesi, eski `1 + round(score * 4)` yuvarlamasının yerini aldı.
	# Yuvarlama tam .5 sınırında oturduğunda tek bir oda yıldızı ileri geri
	# oynatıyordu (simde 4<->5 titremesi ölçüldü); eşikler bunu bitiriyor.
	# Ağırlıklar da yeniden dağıtıldı: eskiden çeşitlilik+temizlik tek başına
	# puanın yarısını verip 3 yıldızı bedavaya taban yapıyordu ve beş yıldızın
	# tamamı yalnızca son iki kademeye sıkışıyordu.
	var star := 1
	for t in eco.star_thresholds:
		if score >= float(t):
			star += 1
	return clampi(star, 1, 5)


# --- Gelir ve vardiya (GDD §5.2) ---------------------------------------

## Mevcut durumda anlık saatlik gelir (kirli odalar hariç, otomasyon payı dahil).
func hourly_income() -> float:
	var smult := float(eco.star_mult[str(star_rating())])
	var occ := float(eco.occupancy_base)
	var hk := housekeeping_active()
	var total := 0.0
	for r in rooms:
		var d := room_def(r.type)
		if d.category == "facility":
			total += float(d.base_income)
		elif d.category == "guest":
			var rate := float(d.base_income) * float(eco.tier_mult[room_tier(r)])
			if hk:
				rate *= float(d.stay_hours) / (float(d.stay_hours) + float(eco.auto_clean_hours))
			elif r.dirty:
				# Kirli oda ARTIK sıfır üretmiyor (bkz. _advance): idle bir
				# oyunda gelirin tamamen durması, telefonu bırakan oyuncuyu
				# cezalandırıyordu. İstilaya dönen oda hâlâ sıfır.
				rate *= 0.0 if room_infested(r) else float(eco.dirty_income_frac)
			total += rate
	return total * smult * occ * prestige_mult() * staff_income_mult() * permanent_income_mult * income_boost_mult()


func staff_count() -> int:
	return maxi(1, ceili(rooms.size() * float(eco.staff_per_room)))


## Vardiya saatlik oranı yalnızca shift_rates'te TANIMLI süreler için var
## (1/4/8/24). `hours` her zaman arayüzden gelmiyor: otomatik yenileme onu
## kayıttaki `last_shift_hours` alanından okuyor, yani bozuk bir kayıt buraya
## 0, -5 ya da 999 sokabiliyordu ve sözlük erişimi çalışma zamanı hatası
## veriyordu. Tanımsız süre için maliyet 0'dır; başlatma yolları zaten
## start_shift/buy_auto_renew içinde geçerli süreyi ayrıca doğruluyor.
func shift_cost(hours: int) -> int:
	if not eco.shift_rates.has(str(hours)):
		return 0
	return int(staff_count() * hours * int(eco.shift_rates[str(hours)]) * staff_cost_mult())


## hours saatlik otomatik yenileme hakkı satın almanın bedeli — normal
## vardiya maliyetinin eco.auto_renew.price_mult katı (elle her seferinde
## vardiya başlatmaktan kurtaran bir kolaylık ücreti, kasıtlı olarak normal
## vardiyadan pahalı — kullanıcı isteği: "çok ucuz olmasın").
func auto_renew_buy_cost(hours: int) -> int:
	return ceili(float(shift_cost(hours)) * float(eco.auto_renew.price_mult))


## hours saatlik (tek seferde en fazla 24) otomatik yenileme hakkı satın
## alır; bankaya eklenir ve _try_auto_renew() her yenilemede buradan düşer.
func buy_auto_renew(hours: int) -> bool:
	if hours <= 0 or hours > 24:
		return false
	var cost := auto_renew_buy_cost(hours)
	if coins < cost:
		return false
	coins -= cost
	auto_renew_hours_left += float(hours)
	state_changed.emit()
	Analytics.track("auto_renew_buy", {"hours": hours})
	return true


# --- Personel kalitesi (geç oyun aktif karar katmanı) -------------------

## Verilen (veya mevcut) kademenin yükseltme maliyeti. Her kademe bir
## öncekinden cost_mult kat pahalı — azalan getiri, gerçek bir yatırım kararı.
func staff_upgrade_cost(tier: int = -1) -> int:
	var t: int = staff_tier if tier < 0 else tier
	return int(float(eco.staff_upgrade.base_cost) * pow(float(eco.staff_upgrade.cost_mult), t))


func staff_cost_mult() -> float:
	return pow(1.0 - float(eco.staff_upgrade.cost_reduction_pct), staff_tier)


func staff_income_mult() -> float:
	return pow(1.0 + float(eco.staff_upgrade.income_boost_pct), staff_tier)


func can_buy_staff_upgrade() -> bool:
	return staff_tier < int(eco.staff_upgrade.max_tier) \
		and coins - staff_upgrade_cost() >= min_shift_reserve()


func buy_staff_upgrade() -> bool:
	if not can_buy_staff_upgrade():
		return false
	simulate_to(now())
	coins -= staff_upgrade_cost()
	staff_tier += 1
	_check_progress()
	state_changed.emit()
	Analytics.track("staff_upgrade")
	return true


# --- Reklam bonusu + IAP (Faz 5 Aşama A) --------------------------------

## Şu an geçerli geçici gelir çarpanı — süre dolmuşsa 1.0.
func income_boost_mult() -> float:
	return boost_mult if now() < boost_end_unix else 1.0


## Ads.show_rewarded() ödülü sonrası çağrılır: real_minutes gerçek dakika
## cinsindendir (time_scale ile test hızlandırması tutarlılığı için ölçeklenir,
## bkz. start_shift()'teki aynı desen).
func start_income_boost(real_minutes: float, mult: float) -> void:
	simulate_to(now())
	boost_end_unix = maxf(boost_end_unix, now()) + real_minutes * 60.0 / time_scale
	boost_mult = mult
	state_changed.emit()


func shift_active() -> bool:
	return now() < shift_end_unix


func shift_remaining_game_hours() -> float:
	return maxf(0.0, (shift_end_unix - now()) * time_scale / 3600.0)


func start_shift(hours: int) -> bool:
	if shift_active():
		return false
	# Yalnızca tabloda TANIMLI süreler başlatılabilir. shift_cost tanımsız süre
	# için 0 döndüğü (ve artık patlamadığı) için bu kapı şart: aksi halde
	# bozuk bir kayıttan gelen 999 saatlik bir vardiya BEDAVA başlardı.
	if not eco.shift_rates.has(str(hours)):
		return false
	var cost := shift_cost(hours)
	if coins < cost:
		return false
	simulate_to(now())
	coins -= cost
	shift_end_unix = now() + hours * 3600.0 / time_scale
	last_shift_hours = hours
	stat_shifts += 1
	shift_history.append({"hours": hours, "cost": cost, "at": now()})
	if shift_history.size() > 20:
		shift_history.pop_front()
	_check_progress()
	state_changed.emit()
	Analytics.track("shift_start", {"hours": hours})
	return true


## Vardiyanın kalan kısmını elmasla anında bitirmenin bedeli.
func skip_shift_gem_cost() -> int:
	if not shift_active():
		return 0
	return maxi(1, ceili(shift_remaining_game_hours() / float(eco.gem_skip_hours)))


## Elmas harcayarak vardiyanın kalanını anında işler ve vardiyayı bitirir.
func skip_shift() -> bool:
	if not shift_active():
		return false
	var cost := skip_shift_gem_cost()
	if gems < cost:
		return false
	simulate_to(now())
	gems -= cost
	_advance(shift_remaining_game_hours())
	shift_end_unix = now()
	# Oyuncu vardiyayı BİLEREK bitirdi — otomatik yenileme bir sonraki
	# karede aynı vardiyayı anında yeniden başlatmasın ("bitirme çalışmıyor"
	# izlenimi veriyordu). Bir sonraki elle başlatılan vardiyayla otomatik
	# yenileme yine devreye girer.
	last_shift_hours = 0
	_check_progress()
	state_changed.emit()
	Analytics.track("spend_virtual_currency", {"virtual_currency_name": "gem", "value": cost, "item_name": "skip_shift"})
	return true


func simulate_to(to_unix: float) -> void:
	if last_sim_unix <= 0.0:
		last_sim_unix = to_unix
		return
	# Çevrimdışı kazanç tavanı (GDD §10.2 saat güvenliği): burada, load_game()
	# özelinde değil, HER simulate_to() çağrısında uygulanır. Mobilde (iOS/
	# Android) uygulama kapatılmadan günlerce arka planda askıya alınıp geri
	# dönülebilir — bu durumda _process() askıdayken hiç çalışmaz ve
	# load_game() tekrar tetiklenmez, yalnızca askıdan dönüşte kaldığı yerden
	# devam eder. Kapak yalnızca yüklemede olsaydı bu senaryoda (kapatmadan
	# askıya alma) hiç devreye girmezdi.
	var cap_real_seconds := float(eco.offline_cap_hours) * 3600.0 / time_scale
	var gap := to_unix - last_sim_unix
	# Arka plan tam-verim: last_sim_unix yalnızca _process() çalışırken
	# ilerler, yani büyük bir gap = uygulama askıda/kapalıyken geçen gerçek
	# süre. Bu süre boyunca (24 saatlik kapağa kadar) oda hiç kirlenmeden tam
	# hızda üretir — ön plandaki kare-kare ilerlemede (küçük gap) kirlenme/
	# temizlik mekaniği aynen aktif kalır.
	var full_efficiency := gap > BACKGROUND_CATCHUP_THRESHOLD_SECONDS
	if gap > cap_real_seconds:
		# last_sim_unix'i yalnızca ileri atlamak yetmez: shift_end_unix de aynı
		# miktarda ileri kaydırılmalı, yoksa auto-renew döngüsü, atılan süre
		# boyunca (gerçek gelir üretmeden) tek tek "hayalet" vardiya yenilemesi
		# yaparak coin harcar — kapak yalnızca geliri 24 saatle sınırlar ama
		# harcamayı sınırlamaz, oyuncu dönüşte gelirsiz coin kaybına uğrar.
		var discard := gap - cap_real_seconds
		last_sim_unix += discard
		shift_end_unix += discard
	# Vardiya biterken hâlâ ilerlenecek zaman kaldıysa (uzun süre uzakta
	# kalınmış olabilir) ve otomatik yenileme açıksa, art arda yeni vardiyalar
	# başlatarak boşta geçen süreyi engelle. guard, coin biterse veya yenileme
	# kapalıysa sonsuz döngüye girmeden çıkışı garanti eder.
	var guard := 0
	while true:
		var accrue_end := minf(to_unix, shift_end_unix)
		if accrue_end > last_sim_unix:
			var game_hours := (accrue_end - last_sim_unix) * time_scale / 3600.0
			_advance(game_hours, full_efficiency)
			last_sim_unix = accrue_end
		if last_sim_unix >= to_unix or shift_end_unix > to_unix:
			break
		guard += 1
		if guard > 2000 or not _try_auto_renew():
			break
	last_sim_unix = maxf(last_sim_unix, to_unix)
	if _rooms_changed_in_sim:
		_rooms_changed_in_sim = false
		state_changed.emit()


## Bir vardiya süresi dolduğunda (ve hâlâ ilerlenecek zaman varsa) otomatik
## olarak aynı süreyle bir yenisini başlatmayı dener. Yalnızca en az bir kez
## elle vardiya başlatılmışsa (last_shift_hours > 0) devreye girer.
func _try_auto_renew() -> bool:
	if last_shift_hours <= 0 or auto_renew_hours_left <= 0.0:
		return false
	# last_shift_hours KAYITTAN geliyor, arayüzden değil — tanımsız bir süre
	# bedava ve keyfi uzunlukta bir vardiya anlamına gelirdi (bkz. start_shift).
	if not eco.shift_rates.has(str(last_shift_hours)):
		return false
	var cost := shift_cost(last_shift_hours)
	if coins < cost:
		return false
	coins -= cost
	auto_renew_hours_left = maxf(0.0, auto_renew_hours_left - float(last_shift_hours))
	var started_at := shift_end_unix
	shift_end_unix += last_shift_hours * 3600.0 / time_scale
	stat_shifts += 1
	auto_renew_count += 1
	auto_renew_spent += cost
	shift_history.append({"hours": last_shift_hours, "cost": cost, "at": started_at, "auto": true})
	if shift_history.size() > 20:
		shift_history.pop_front()
	_check_progress()
	return true


## Vardiya penceresi içindeki game_hours kadar ilerlet. full_efficiency=true
## yalnızca simulate_to()'nun arka plan (offline) kısmı için geçilir — odalar
## Temizlik Odası'na sahip olmasa bile hiç kirlenmeden tam hızda üretir.
func _advance(game_hours: float, full_efficiency: bool = false) -> void:
	var smult := float(eco.star_mult[str(star_rating())]) * prestige_mult() * staff_income_mult() \
		* permanent_income_mult * income_boost_mult()
	var occ := float(eco.occupancy_base)
	var hk := housekeeping_active() or full_efficiency
	for r in rooms:
		var d := room_def(r.type)
		if d.category == "facility":
			pending_income += float(d.base_income) * game_hours * smult * occ
		elif d.category == "guest":
			var rate := float(d.base_income) * float(eco.tier_mult[room_tier(r)]) * smult * occ
			if hk:
				# Otomasyon: temizlik molaları duty oranıyla modellenir, oda hiç "kirli" kalmaz.
				var duty := float(d.stay_hours) / (float(d.stay_hours) + float(eco.auto_clean_hours))
				pending_income += rate * game_hours * duty
				if r.dirty:
					r.dirty = false
					r["dirty_hours"] = 0.0
					_rooms_changed_in_sim = true
			else:
				if r.dirty:
					# Kirli bırakılan oda zamanla istilaya döner (Hotel City'deki
					# hamamböceği): eşik aşımında temizlik paralı hale gelir.
					#
					# Kirli oda ARTIK gelirin tamamını kesmiyor, dirty_income_frac
					# kadarını üretmeye devam ediyor. Sıfır üretim, ön planda
					# duran ama dokunmayan oyuncunun gelirini iki dakikada
					# tamamen durduruyordu — idle bir oyunda ters bir teşvik,
					# üstelik arka planda (full_efficiency) oda hiç kirlenmediği
					# için "uzaklaş" ödüllendirilip "izle" cezalandırılıyordu.
					# Temizlik hâlâ değerli: dokunmak geliri 4 katına çıkarır.
					var before_inf := room_infested(r)
					if not before_inf:
						pending_income += rate * game_hours * float(eco.dirty_income_frac)
					r["dirty_hours"] = float(r.get("dirty_hours", 0.0)) + game_hours
					if room_infested(r) != before_inf:
						_rooms_changed_in_sim = true
					continue
				var earn_h := minf(game_hours, float(r.clean_left))
				pending_income += rate * earn_h
				r.clean_left = float(r.clean_left) - earn_h
				if r.clean_left <= 0.0001:
					r.dirty = true
					# Tek büyük ilerletmede (çevrimdışı) kirlenme anından sonra
					# kalan saatler de kirli geçmiştir — istila birikimine say.
					# O saatler de kirli oranıyla üretir (istilaya dönene kadar).
					var dirty_h := game_hours - earn_h
					var inf_at := float(eco.infest.after_hours)
					pending_income += rate * minf(dirty_h, inf_at) * float(eco.dirty_income_frac)
					r["dirty_hours"] = float(r.get("dirty_hours", 0.0)) + dirty_h
					_rooms_changed_in_sim = true


## Kirli oda eşik saatten uzun kirli kaldıysa istilaya dönmüştür:
## temizlik artık bedava değildir (eco.infest.clean_cost).
func room_infested(r: Dictionary) -> bool:
	return bool(r.dirty) and float(r.get("dirty_hours", 0.0)) >= float(eco.infest.after_hours)


func clean_cost(index: int) -> int:
	if index < 0 or index >= rooms.size():
		return 0
	return int(eco.infest.clean_cost) if room_infested(rooms[index]) else 0


func clean_room(index: int) -> bool:
	if index < 0 or index >= rooms.size():
		return false
	var r: Dictionary = rooms[index]
	if not r.dirty:
		return false
	simulate_to(now())
	var cost := clean_cost(index)
	if coins < cost:
		return false
	coins -= cost
	r.dirty = false
	r["dirty_hours"] = 0.0
	r.clean_left = float(room_def(r.type).get("stay_hours", 0))
	stat_cleans += 1
	add_xp(2)
	_check_progress()
	state_changed.emit()
	Analytics.track("room_clean")
	return true


## Uyuyan misafiri dürtme: günlük tavanlı, şansa bağlı "gizli müfettiş"
## bonusu. rng_override testler için deterministik zar (0..1 arası);
## negatif bırakılırsa gerçek rastgele kullanılır.
func pokes_left() -> int:
	if poke_day != daily_day_index():
		return int(eco.poke.daily_cap)
	return maxi(0, int(eco.poke.daily_cap) - poke_count)


func poke_guest(rng_override: float = -1.0) -> int:
	if pokes_left() <= 0:
		return 0
	if poke_day != daily_day_index():
		poke_day = daily_day_index()
		poke_count = 0
	poke_count += 1
	var roll := rng_override if rng_override >= 0.0 else randf()
	if roll >= float(eco.poke.chance):
		state_changed.emit()
		return 0
	var bonus := int(eco.poke.base) + int(eco.poke.per_star) * star_rating()
	coins += bonus
	add_xp(1)
	_check_progress()
	state_changed.emit()
	return bonus


## Kaçan misafiri yakalama: vardiya sırasında sokakta yürüyüp giden misafire
## dokununca saatlik gelirin bir kesri kadar bonus verir (Hotel City'deki
## "müşteriyi resepsiyona sürükleme"). UI zaten aynı anda tek misafir gösterip
## ~25 sn'de bir doğuruyor; burdaki kontrol UI atlanıp fonksiyon doğrudan/hızlı
## çağrılsa bile aynı aralığı oyun mantığı tarafında da garanti eder.
func catch_guest() -> int:
	if not shift_active():
		return 0
	if now() - last_catch_unix < float(eco.catch.interval_real_seconds):
		return 0
	last_catch_unix = now()
	simulate_to(now())
	var bonus := maxi(5, int(hourly_income() * float(eco.catch.bonus_hourly_frac)))
	coins += bonus
	add_xp(1)
	_check_progress()
	state_changed.emit()
	return bonus


## Kasaya dışarıdan gelir ekler — bugün tek çağıran, "sen yokken" modalındaki
## ödüllü reklamla ikiye katlama (bkz. main.gd _show_offline_popup). Doğrudan
## coin vermek yerine kasaya yazılır: oyuncu yine normal Collect akışıyla
## toplar, XP ve istatistikler tek yoldan işler.
func add_pending_income(amount: int) -> void:
	if amount <= 0:
		return
	pending_income += float(amount)
	state_changed.emit()


func collect() -> int:
	simulate_to(now())
	var amount := int(pending_income)
	if amount <= 0:
		return 0
	pending_income -= amount
	coins += amount
	stat_collects += 1
	stat_collected_total += amount
	add_xp(maxi(1, int(amount / 10.0)))
	_check_progress()
	state_changed.emit()
	return amount


# --- Satın alma --------------------------------------------------------

## Oda sayısı arttıkça personel maliyeti de artar (staff_per_room). Bu, en
## ucuz (1 saatlik) vardiyayı her zaman karşılayabilmek için tutulması
## gereken coin miktarıdır — harcama bunun altına düşürmemelidir, yoksa
## oyuncu hiç vardiya başlatamayan bir çıkmaza girebilir.
func min_shift_reserve(extra_rooms: int = 0) -> int:
	var staff := maxi(1, ceili((rooms.size() + extra_rooms) * float(eco.staff_per_room)))
	if not eco.shift_rates.has("1"):
		return 0
	return staff * int(eco.shift_rates["1"])


func can_buy_room(type: String) -> bool:
	var d := room_def(type)
	if not has_room_type(type):
		return false
	if level() < int(d.unlock_level) or coins - int(d.price) < min_shift_reserve(1):
		return false
	return _find_open_slot(type).x >= 0


## "Nereye koyacağını seçmeden hızlı ekle" — sığan ilk boş hücreye yerleştirir.
## Oyuncunun belirli bir konum seçtiği akış için bkz. `place_room`.
func buy_room(type: String) -> bool:
	if not can_buy_room(type):
		return false
	var slot := _find_open_slot(type)
	simulate_to(now())
	coins -= int(room_def(type).price)
	rooms.append(make_room(type, slot.x, slot.y))
	_check_progress()
	state_changed.emit()
	Analytics.track("room_buy", {"room_type": type, "rooms": rooms.size()})
	return true


## Eşyanın elmasla mı (premium) yoksa coin'le mi satıldığını söyler.
func item_is_premium(it: Dictionary) -> bool:
	return int(it.get("gem_price", 0)) > 0


## Dekorasyon dürtmesi için: seviye kilidi açık en ucuz coin'li eşyanın
## fiyatı (-1 = alınabilir eşya yok). UI, boş odada bu tutar karşılanıyorsa
## "Dekore et!" rozeti gösterir.
func cheapest_item_price() -> int:
	var best := -1
	for it in eco.items:
		# Yalnızca dekor-eklenti eşyalar (anchor'lı) — taban eşyaları
		# (wallpaper/floor/bed) ücretsiz varsayılan gelir, "dekore et!"
		# dürtmesinin kastettiği satın alınabilir bir eşya değildir.
		if not it.has("anchor") or item_is_premium(it) or level() < int(it.get("unlock_level", 1)):
			continue
		if best < 0 or int(it.price) < best:
			best = int(it.price)
	return best


func can_afford_item(it: Dictionary) -> bool:
	if item_is_premium(it):
		return gems >= int(it.gem_price)
	return coins - int(it.price) >= min_shift_reserve()


## Bir eşyanın belirli bir odada zaten olup olmadığını söyler. Eşyalar odaya
## yalnızca birer kez eklenebilir — aksi halde en ucuz/en erken açılan eşya
## (ör. Masa Lambası/Basit Yatak) tekrar tekrar alınarak kademe eşiği neredeyse
## bedavaya sömürülebilir (tier_thresholds tüm eşyaların birer kez toplanacağı
## varsayımıyla kurulu: 12 eşyanın SP toplamı 645, en üst eşik 550).
func room_has_item(room_index: int, item_id: String) -> bool:
	if room_index < 0 or room_index >= rooms.size():
		return false
	return item_id in rooms[room_index].items


func buy_item(room_index: int, item_id: String) -> bool:
	if room_index < 0 or room_index >= rooms.size():
		return false
	var it := item_def(item_id)
	# Yalnızca dekor-eklenti eşyalar (anchor'lı) buradan eklenir; taban
	# eşyaları (duvar kağıdı/zemin/yatak, "slot"lı) `upgrade_base` üzerinden
	# değiştirilir — bkz. plan, "base-replace vs decor-additive eşya ayrımı".
	if it.is_empty() or not it.has("anchor") or not can_afford_item(it) or level() < int(it.get("unlock_level", 1)):
		return false
	if room_has_item(room_index, item_id):
		return false
	simulate_to(now())
	if item_is_premium(it):
		gems -= int(it.gem_price)
	else:
		coins -= int(it.price)
	rooms[room_index].items.append(item_id)
	_check_progress()
	state_changed.emit()
	Analytics.track("item_buy", {"item_id": item_id, "premium": item_is_premium(it)})
	return true


## Oda "taban" eşyasını değiştirir (duvar kağıdı/zemin/yatak) — eskisinin
## yerine geçer (items[] dizisine EKLENMEZ, biriktirilmez). Her oda ücretsiz
## varsayılanla gelir (bkz. `make_room`); bu yalnızca YÜKSELTME içindir.
func upgrade_base(room_index: int, item_id: String) -> bool:
	if room_index < 0 or room_index >= rooms.size():
		return false
	var it := item_def(item_id)
	var slot: String = String(it.get("slot", ""))
	if it.is_empty() or slot.is_empty() or not can_afford_item(it) or level() < int(it.get("unlock_level", 1)):
		return false
	var base: Dictionary = rooms[room_index].get("base", {})
	if String(base.get(slot, "")) == item_id:
		return false  # zaten bu eşyaya sahip — no-op alım reddi
	simulate_to(now())
	if item_is_premium(it):
		gems -= int(it.gem_price)
	else:
		coins -= int(it.price)
	base[slot] = item_id
	rooms[room_index]["base"] = base
	_check_progress()
	state_changed.emit()
	Analytics.track("item_buy", {"item_id": item_id, "base": true})
	return true


# --- Hazır dekor paketleri (Hotel City "pre-decorated rooms") -----------

func bundle_def(id: String) -> Dictionary:
	for b in eco.get("bundles", []):
		if b.id == id:
			return b
	return {}


## Paket fiyatı: eşyaların toplamı üzerinden indirim (tek tek almaktan ucuz).
func bundle_price(b: Dictionary) -> int:
	var total := 0.0
	for iid in b.get("items", []):
		total += float(item_def(iid).get("price", 0))
	return int(round(total * (1.0 - float(b.get("discount", 0.0)))))


## Paket kilidi: içindeki en yüksek seviyeli eşyanın kilidiyle aynı.
func bundle_unlock_level(b: Dictionary) -> int:
	var lv := 1
	for iid in b.get("items", []):
		lv = maxi(lv, int(item_def(iid).get("unlock_level", 1)))
	return lv


func can_buy_bundle(b: Dictionary) -> bool:
	if b.is_empty():
		return false
	return level() >= bundle_unlock_level(b) \
		and coins - bundle_price(b) >= min_shift_reserve()


func buy_bundle(room_index: int, bundle_id: String) -> bool:
	if room_index < 0 or room_index >= rooms.size():
		return false
	var b := bundle_def(bundle_id)
	if not can_buy_bundle(b):
		return false
	simulate_to(now())
	coins -= bundle_price(b)
	for iid in b.items:
		if not room_has_item(room_index, iid):
			rooms[room_index].items.append(iid)
	_check_progress()
	state_changed.emit()
	Analytics.track("bundle_buy", {"bundle_id": bundle_id})
	return true


# --- Oda taşıma / satma -------------------------------------------------

## Satış iadesi: oda + coin'li eşya bedellerinin sell_refund oranı.
func room_sell_value(index: int) -> int:
	if index < 0 or index >= rooms.size():
		return 0
	var r: Dictionary = rooms[index]
	var total := float(room_def(r.type).price)
	total += _item_price_sum(r, "price")
	return int(total * float(eco.sell_refund))


## Bir odadaki tüm eşyaların (liste + taban yuvalar) verilen fiyat alanının
## toplamı. Kimlikler dize olup olmadığına bakılarak okunur — bkz. room_score,
## aynı gerekçe (bozuk kayıtta sayı/sözlük gelebiliyor).
func _item_price_sum(r: Dictionary, field: String) -> float:
	var total := 0.0
	for iid in r.get("items", []):
		if typeof(iid) == TYPE_STRING:
			total += float(item_def(iid).get(field, 0))
	var base: Variant = r.get("base", {})
	if typeof(base) == TYPE_DICTIONARY:
		for slot_item in (base as Dictionary).values():
			if typeof(slot_item) == TYPE_STRING:
				total += float(item_def(slot_item).get(field, 0))
	return total


## Premium (elmaslı) eşyaların iadesi elmas olarak yapılır.
func room_sell_gem_value(index: int) -> int:
	if index < 0 or index >= rooms.size():
		return 0
	return int(_item_price_sum(rooms[index], "gem_price") * float(eco.sell_refund))


func sell_room(index: int) -> bool:
	if index < 0 or index >= rooms.size() or rooms.size() <= 1:
		return false
	simulate_to(now())
	coins += room_sell_value(index)
	gems += room_sell_gem_value(index)
	rooms.remove_at(index)
	state_changed.emit()
	Analytics.track("room_sell", {"rooms": rooms.size()})
	return true


# --- XP / seviye (GDD §5.3) --------------------------------------------

const XP_TABLE_LEVELS := 400

## Cumulative XP per level, built once from the two curves. Cached because the
## curve is defined by per-level costs and level() walks it from the bottom.
var _xp_table: Array = []

## Cost of a single level on either raw curve. The curve is authored as a
## cumulative formula, so a level's own price is the difference of neighbours.
func _xp_step_early(n: int) -> float:
	var b := float(eco.xp_curve_early.base)
	var e := float(eco.xp_curve_early.exp)
	return b * (pow(n - 1, e) - pow(n - 2, e))


func _xp_step_late(n: int) -> float:
	var b := float(eco.xp_curve.base)
	var e := float(eco.xp_curve.exp)
	return b * (pow(n - 1, e) - pow(n - 2, e))


## İki parçalı eğri: seviye ~1-10 hızlı/düz (anlık tatmin), seam_level'dan
## sonra dik eğri (xp_curve) devam eder.
##
## Eğri SEVİYE BAŞI maliyet üzerinden kuruluyor, kümülatif formülden değil.
## Sebebi: kümülatifi seam'de birleştirmek toplamı sürekli yapar ama türevi
## yapmaz — seviye başı maliyet 163'ten 1577'ye tek adımda sıçrıyordu (×9.67)
## ve süreksizliğin tamamı tek bir seviyeye biniyordu (ölçüm: seviye 11 tek
## başına 5 session, komşuları 1).
##
## `blend_levels` seam'den sonraki N seviyede iki eğrinin maliyetlerini
## harmanlar. Harman LOGARİTMİK: XP maliyetleri çarpımsal büyüdüğü için
## doğrusal lerp bandın başında yine bir sıçrama bırakır, log uzayında lerp ise
## farkı seviye başına eşit ORANA böler. Band bitince geç eğrinin seviye başı
## maliyeti aynen devam eder, yalnızca daha düşük bir toplama bağlanır.
##
## `blend_levels: 0` eski davranışı birebir üretir (migration_check bunu bekler).
func _build_xp_table() -> void:
	var seam := int(eco.xp_curve_early.seam_level)
	var blend := maxi(0, int(eco.xp_curve_early.get("blend_levels", 0)))
	_xp_table = [0, 0]  # index 0 unused, level 1 costs nothing
	var total := 0.0
	for n in range(2, XP_TABLE_LEVELS + 1):
		var step := 0.0
		if n <= seam:
			step = _xp_step_early(n)
		elif n > seam + blend:
			step = _xp_step_late(n)
		else:
			var t := float(n - seam) / float(blend)
			var lo := maxf(1.0, _xp_step_early(n))
			var hi := maxf(1.0, _xp_step_late(n))
			step = exp(lerp(log(lo), log(hi), t))
		total += step
		_xp_table.append(int(total))


func xp_for_level(n: int) -> int:
	if n <= 1:
		return 0
	if _xp_table.is_empty():
		_build_xp_table()
	if n < _xp_table.size():
		return int(_xp_table[n])
	# Beyond the table the late curve is pure power law; extend from the last
	# tabulated level so a runaway save still gets a monotonic answer.
	var last := int(_xp_table[_xp_table.size() - 1])
	var top := _xp_table.size() - 1
	var b := float(eco.xp_curve.base)
	var e := float(eco.xp_curve.exp)
	return last + int(b * (pow(n - 1, e) - pow(top - 1, e)))


func level() -> int:
	var n := 1
	while xp >= xp_for_level(n + 1):
		n += 1
	return n


func add_xp(amount: int) -> void:
	var before := level()
	xp += amount
	var gained := level() - before
	if gained > 0:
		gems += int(eco.levelup_gems) * gained
		leveled_up.emit(level())


# --- Prestij: kalıcı gelir çarpanı karşılığında devretme -----------------

## Devretmenin ödülü artık sabit değil, O TURDA kazanılan coin'e bağlı
## (stat_collected_total devirde sıfırlanır, yani "son devirden bu yana").
## Karekök eğrisi, puanı ikiye katlamak için ~4 kat kazanç ister — türün
## standart bandı (AdVenture Capitalist sqrt, Cookie Clicker küp kök).
## Eşdeğer turlar eşdeğer öder, geçmişten bağımsız: 24 saatlik çevrimdışı
## tavanı olan bir oyunda doğru olan model budur.
func prestige_points_for(collected: int) -> int:
	var base := float(eco.prestige.points_base)
	if collected <= 0 or base <= 0.0:
		return 0
	return int(pow(float(collected) / base, float(eco.prestige.points_exp)))


## Şimdi devredilirse kazanılacak puan — arayüz bunu "devretmeden önce ne
## alacağım" önizlemesi olarak gösterir.
func prestige_gain() -> int:
	return prestige_points_for(stat_collected_total)


## Her prestij puanı gelire kalıcı bir çarpan ekler (bileşik değil, toplamsal).
func prestige_mult() -> float:
	return 1.0 + float(eco.prestige.mult_per_point) * prestige_points


## Devir sonrası çarpanın ne olacağı (arayüz önizlemesi).
func prestige_mult_after() -> float:
	return 1.0 + float(eco.prestige.mult_per_point) * (prestige_points + prestige_gain())


## Seviye kilidi TEK başına yetmez: hiç puan kazandırmayan bir devir, oyuncuya
## ilerlemesini bedavaya sildirirdi.
func can_prestige() -> bool:
	return level() >= int(eco.prestige.min_level) and prestige_gain() >= 1


## Oteli devreder: kazanılan puan kalıcı olarak eklenir, ilerlemenin geri
## kalanı (coin, oda, görev, başarım vb.) new_game() ile sıfırlanır.
func do_prestige() -> bool:
	if not can_prestige():
		return false
	simulate_to(now())
	prestige_points += prestige_gain()
	prestige_level += 1
	new_game()
	Analytics.track("prestige", {"new_prestige_level": prestige_level})
	return true


# --- Görevler (GDD §4.7) -----------------------------------------------

func current_quest() -> Dictionary:
	if quest_index >= quests.size():
		return {}
	return quests[quest_index]


func quest_progress(q: Dictionary) -> Array:
	# [mevcut, hedef]
	var target := int(q.get("target", 1))
	match String(q.type):
		"start_shifts":
			return [stat_shifts, target]
		"collects":
			return [stat_collects, target]
		"collect_total":
			return [stat_collected_total, target]
		"cleans":
			return [stat_cleans, target]
		"rooms":
			return [rooms.size(), target]
		"floors":
			return [floors, target]
		"star":
			return [star_rating(), target]
		"own_type":
			return [1 if has_type(String(q.get("room", ""))) else 0, 1]
		"tier":
			var best := 0
			for r in rooms:
				if room_def(r.type).category == "guest":
					best = maxi(best, room_tier(r))
			return [best, target]
		"level":
			return [level(), target]
	return [0, target]


func _quest_done(q: Dictionary) -> bool:
	var p := quest_progress(q)
	return p[0] >= p[1]


func _check_quests() -> void:
	while true:
		var q := current_quest()
		if q.is_empty() or not _quest_done(q):
			break
		coins += int(q.get("reward_coins", 0))
		gems += int(q.get("reward_gems", 0))
		quest_index += 1
		quest_completed.emit(q)


# --- Başarımlar ----------------------------------------------------------

## Görevlerden farklı olarak sırasız: her başarım bağımsız kontrol edilir
## ve hedefine ulaşınca kalıcı olarak (bir kez) ödül verir.
func _check_achievements() -> void:
	for a: Dictionary in achievements:
		var id := String(a.id)
		if unlocked_achievements.has(id):
			continue
		var p := quest_progress(a)
		if p[0] >= p[1]:
			coins += int(a.get("reward_coins", 0))
			gems += int(a.get("reward_gems", 0))
			unlocked_achievements.append(id)
			achievement_unlocked.emit(a)


func _check_progress() -> void:
	star_earned = maxi(star_earned, _star_computed())
	_check_quests()
	_check_achievements()


## Kaydı siler ve sıfırdan başlatır (Ayarlar → Kaydı sıfırla). Prestij de dahil
## tüm ilerlemeyi siler — do_prestige()'den farklı olarak çarpanı korumaz.
func reset_game() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	prestige_level = 0
	prestige_points = 0
	new_game()
	save_game()


# --- Arayüz dili -------------------------------------------------------

## Kaydedilmiş dil tercihini TranslationServer'a uygular. Boş tercihte motorun
## açılışta cihazdan aldığı diline geri dönülür — bu yüzden o değer bir kez
## saklanır (set_locale çağrıldıktan sonra artık okunamaz).
func apply_language() -> void:
	if _system_locale == "":
		_system_locale = TranslationServer.get_locale()
	TranslationServer.set_locale(language if language != "" else _system_locale)


## Ayarlar'daki seçicinin sırayla dolaştığı yardımcı.
func cycle_language() -> void:
	var codes: Array = []
	for l in LANGUAGES:
		codes.append(String(l.code))
	var i := codes.find(language)
	language = String(codes[(i + 1) % codes.size()]) if i >= 0 else ""
	apply_language()
	save_game()


func language_name() -> String:
	for l in LANGUAGES:
		if String(l.code) == language:
			return String(l.name)
	return String(LANGUAGES[0].name)


# --- Kayıt (GDD §10.1–10.2) --------------------------------------------

func _save_dict() -> Dictionary:
	return {
		"save_version": SAVE_VERSION,
		"coins": coins,
		"gems": gems,
		"xp": xp,
		"floors": floors,
		"rooms": rooms,
		"shift_end_unix": shift_end_unix,
		"pending_income": pending_income,
		"last_sim_unix": last_sim_unix,
		"quest_index": quest_index,
		"stat_shifts": stat_shifts,
		"stat_collects": stat_collects,
		"stat_collected_total": stat_collected_total,
		"stat_cleans": stat_cleans,
		"shift_history": shift_history,
		"unlocked_achievements": unlocked_achievements,
		"prestige_level": prestige_level,
		"prestige_points": prestige_points,
		"star_earned": star_earned,
		"time_scale": time_scale,
		"sound_on": sound_on,
		"music_on": music_on,
		"auto_renew_hours_left": auto_renew_hours_left,
		"last_shift_hours": last_shift_hours,
		"daily_streak": daily_streak,
		"last_daily_claim_day": last_daily_claim_day,
		"poke_day": poke_day,
		"poke_count": poke_count,
		"staff_tier": staff_tier,
		"boost_end_unix": boost_end_unix,
		"boost_mult": boost_mult,
		"remove_ads": remove_ads,
		"permanent_income_mult": permanent_income_mult,
		"tutorial_seen": tutorial_seen,
		"floor_blocks": floor_blocks,
		"next_room_id": _next_room_id,
		"hotel_name": hotel_name,
		"language": language,
	}


func save_game(path: String = SAVE_PATH) -> void:
	if capture_mode:
		return
	simulate_to(now())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_save_dict()))


## Eski kayıtları adım adım güncel sürüme taşır. Her case tek bir sürüm
## atlaması yapar; yeni sürüm eklerken buraya yeni bir case eklenir.
func _migrate_save(data: Dictionary) -> Dictionary:
	var v := int(data.get("save_version", 0))
	while v < SAVE_VERSION:
		match v:
			2:
				# v3: vardiya geçmişi + ses ayarları eklendi
				if not data.has("shift_history"):
					data["shift_history"] = []
				if not data.has("sound_on"):
					data["sound_on"] = true
				if not data.has("music_on"):
					data["music_on"] = true
			3:
				# v4: başarımlar eklendi
				if not data.has("unlocked_achievements"):
					data["unlocked_achievements"] = []
			4:
				# v5: prestij eklendi
				if not data.has("prestige_level"):
					data["prestige_level"] = 0
			5:
				# v6: otomatik vardiya yenileme eklendi. last_shift_hours
				# bilerek 0 bırakılır — mevcut oyuncular güncellemeden sonra
				# vardiyayı bir kez daha elle başlatınca zincir devreye girer.
				if not data.has("auto_renew_shift"):
					data["auto_renew_shift"] = true
				if not data.has("last_shift_hours"):
					data["last_shift_hours"] = 0
			6:
				# v7: günlük giriş serisi eklendi.
				if not data.has("daily_streak"):
					data["daily_streak"] = 0
				if not data.has("last_daily_claim_day"):
					data["last_daily_claim_day"] = -1
			7:
				# v8: misafir dürtme sayacı eklendi (istila için oda içi
				# dirty_hours alanı .get varsayılanıyla geriye uyumludur).
				if not data.has("poke_day"):
					data["poke_day"] = -1
				if not data.has("poke_count"):
					data["poke_count"] = 0
			8:
				# v9: personel kalitesi eklendi.
				if not data.has("staff_tier"):
					data["staff_tier"] = 0
			9:
				# v10: reklam bonusu + IAP (reklam kaldırma, kazanç çarpanı) eklendi.
				if not data.has("boost_end_unix"):
					data["boost_end_unix"] = 0.0
				if not data.has("boost_mult"):
					data["boost_mult"] = 1.0
				if not data.has("remove_ads"):
					data["remove_ads"] = false
				if not data.has("permanent_income_mult"):
					data["permanent_income_mult"] = 1.0
			10:
				# v11: serbest blok yerleşimi (kat/sütun/footprint) + taban eşya
				# (duvar kağıdı/zemin/yatak) ayrımı eklendi. Eski düz oda dizisi,
				# sabit DEFAULT_FLOOR_OPEN_WIDTH varsayımıyla eski (kat,sütun)
				# konumuna geri haritalanır ki göç sonrası görünüm eskisiyle
				# birebir aynı sırada kalsın (bkz. plan, "En yüksek risk").
				# Tüm göçen odalara güvenlik için 1x1 footprint verilir —
				# çakışma riski taşımayan tek seçenek (bkz. plan, "kasıtlı
				# kapsam daraltmaları").
				var legacy_spf := DEFAULT_FLOOR_OPEN_WIDTH
				var old_rooms: Array = data.get("rooms", [])
				var new_rooms: Array = []
				var bed_tier := {"bed_basic": 1, "bed_wood": 2, "bed_canopy": 3}
				for i in old_rooms.size():
					var r: Dictionary = old_rooms[i]
					var type: String = String(r.get("type", "standard"))
					var d: Dictionary = eco.room_types.get(type, {})
					var old_items: Array = r.get("items", [])
					var base := {"wallpaper": "wallpaper_default", "floor": "floor_default"}
					var new_items := []
					var best_bed := ""
					var best_bed_rank := 0
					for iid in old_items:
						if bed_tier.has(iid):
							if int(bed_tier[iid]) > best_bed_rank:
								best_bed_rank = int(bed_tier[iid])
								best_bed = String(iid)
						else:
							new_items.append(iid)
					if String(d.get("category", "")) == "guest":
						base["bed"] = best_bed if not best_bed.is_empty() else "bed_basic"
					new_rooms.append({
						"id": "r%d" % (i + 1),
						"type": type,
						"floor": i / legacy_spf + 1, "col": i % legacy_spf, "w": 1,
						"items": new_items,
						"base": base,
						"dirty": bool(r.get("dirty", false)),
						"clean_left": float(r.get("clean_left", 0.0)),
						"dirty_hours": float(r.get("dirty_hours", 0.0)),
					})
				data["rooms"] = new_rooms
				if not data.has("floor_blocks"):
					var fb: Array = []
					for _fi in int(data.get("floors", 2)):
						fb.append(legacy_spf)
					data["floor_blocks"] = fb
				if not data.has("next_room_id"):
					data["next_room_id"] = old_rooms.size()
			11:
				# v12: açılış tutorial'ı eklendi. Mevcut oyuncular zaten
				# oteli tanıyor sayılır — tutorial'ı görmemiş gibi yeniden
				# gösterilmesin.
				if not data.has("tutorial_seen"):
					data["tutorial_seen"] = true
			12:
				# v13: vardiya otomatik yenileme ücretsiz aç/kapa yerine
				# tüketilebilir satın alınan saat hakkına dönüştü (bkz.
				# buy_auto_renew). Eski auto_renew_shift alanı bırakılır,
				# göçen oyuncular 0 hakla başlar (satın almaları gerekir).
				if not data.has("auto_renew_hours_left"):
					data["auto_renew_hours_left"] = 0.0
			13:
				# v14: otel adı özelleştirilebilir oldu.
				if not data.has("hotel_name"):
					data["hotel_name"] = "Little Grand Hotel"
			14:
				# v15: arayüz dili seçilebilir oldu. Boş dize = cihaz dili,
				# yani göçen oyuncular bugüne kadarki davranışı korur.
				if not data.has("language"):
					data["language"] = ""
			15:
				# v16: prestij ödülü "devir sayısı × 0.2" yerine o turda
				# kazanılan coin'e bağlı bir PUAN oldu (bkz. prestige_points_for).
				# Eski çarpan 1 + 0.2·devir, yenisi 1 + 0.1·puan: puan =
				# 2 × devir, göçen oyuncunun çarpanını birebir korur.
				if not data.has("prestige_points"):
					data["prestige_points"] = int(data.get("prestige_level", 0)) * 2
			16:
				# v17: yıldız artık cırcır (kazanılan düşmez). Taban 1 ile
				# eklenir; yükleme sonundaki _check_progress() zaten mevcut
				# otelin hak ettiği yıldıza kadar yükseltir.
				if not data.has("star_earned"):
					data["star_earned"] = 1
		v += 1
		data["save_version"] = v
	return data


func load_game(path: String = SAVE_PATH) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return _load_from_dict(parsed)


## Kaydı paylaşılabilir bir metin koduna dönüştürür. Diske yazmadan aynı alan
## kümesini base64'e sarar.
##
## 2026-08-20'den beri OYUNCU ARAYÜZÜNDEN ERİŞİLEMEZ: elle taşıma yolu kaldırıldı,
## kayıt taşımayı hesap bağlama yapıyor. İkili burada duruyor çünkü
## _load_from_dict()'in doğrulama katmanı asıl güvenlik yüzeyi ve
## tests/fuzz_attack.gd bu iki fonksiyon üzerinden onu dövüyor — silmek testi
## değil, korumayı körleştirirdi.
func export_save_code() -> String:
	simulate_to(now())
	return Marshalls.utf8_to_base64(JSON.stringify(_save_dict()))


## Dışa aktarılan bir kodu geçerli oyun durumuna geri yükler. Bozuk/geçersiz
## kodlarda dokunmadan false döner. Arayüzden çağrılmıyor — bkz. yukarıdaki not.
func import_save_code(code: String) -> bool:
	var json_text := Marshalls.base64_to_utf8(code.strip_edges())
	if json_text.is_empty():
		return false
	var parsed = JSON.parse_string(json_text)
	return _load_from_dict(parsed)


## rooms/shift_history gibi alanların Dictionary-tipli alanlara (main.gd'de
## "var r: Dictionary = Game.rooms[i]" gibi) tip hatası vermeden aktarılabileceğini
## doğrular. import_save_code() rastgele bir kaynaktan (forum/Discord/vb.)
## yapıştırılan, tamamen güvenilmeyen bir metni burada JSON'a çevirip doğrudan
## oyun durumuna yazar — bu doğrulama olmadan bozuk/kötü niyetli bir kod önce
## mevcut kaydın üzerine yazılır (bkz. main.gd import akışı), sonra render
## sırasında çökmeye yol açar ve kayıt kurtarılamaz şekilde bozulur.
func _validate_save_dict(data: Dictionary) -> bool:
	var rooms = data.get("rooms", [])
	if typeof(rooms) != TYPE_ARRAY:
		return false
	var seen_room_ids := {}
	var seen_room_cells := {}
	for r in rooms:
		if typeof(r) != TYPE_DICTIONARY:
			return false
		if typeof(r.get("type")) != TYPE_STRING:
			return false
		if typeof(r.get("items", [])) != TYPE_ARRAY:
			return false
		# `base` (duvar kâğıdı/zemin/yatak) tipi de burada tutulmalı:
		# room_score() onu doğrudan `var base: Dictionary = room.get("base", {})`
		# diye alıyor ve yanlış tip orada çalışma zamanı hatası veriyor. O çağrı
		# _load_from_dict'in SONUNDAKİ _check_achievements zincirinden geliyor,
		# yani oyun durumu ÇOKTAN değişmiş oluyor — atomikliği bozan tam olarak
		# bu sınıf (bkz. aşağıdaki numeric_fields notu, aynı gerekçe).
		if typeof(r.get("base", {})) != TYPE_DICTIONARY:
			return false
		# Eşya kimliklerinin kendisi de dize olmalı. Okuyucular (room_score,
		# _item_price_sum) artık dize olmayanı atlıyor ama kapının bunu kabul
		# etmesi için bir sebep yok: geçerli oynanışta asla oluşmaz.
		for iid in r.get("items", []):
			if typeof(iid) != TYPE_STRING:
				return false
		for slot_item in (r.get("base", {}) as Dictionary).values():
			if typeof(slot_item) != TYPE_STRING:
				return false
		for num_field in ["floor", "col", "w"]:
			var val = r.get(num_field)
			if val != null and typeof(val) != TYPE_FLOAT and typeof(val) != TYPE_INT:
				return false
		# İki odanın aynı id'yi veya aynı ızgara hücresini paylaşması geçerli
		# bir oyun durumunda asla oluşmaz — kabul edilirse render/satış/taşıma
		# mantığı hangi odanın "gerçek" olduğu konusunda tutarsız davranır.
		# Kimlik DİZE olmalı. `String(...)` Godot'ta yalnızca belirli tipleri
		# kabul eder; sayı/sözlük gelen bir kayıtta bu satırın kendisi çalışma
		# zamanı hatası veriyordu. Doğrulama kapısının bozuk girdide patlaması,
		# kapıyı işlevsiz kılar — burada her şeyden önce o kapatılıyor.
		var rid_value: Variant = r.get("id", "")
		if typeof(rid_value) != TYPE_STRING:
			return false
		var rid: String = rid_value
		if not rid.is_empty():
			if seen_room_ids.has(rid):
				return false
			seen_room_ids[rid] = true
		if r.get("floor") != null and r.get("col") != null:
			var cell := "%s:%s" % [str(r.get("floor")), str(r.get("col"))]
			if seen_room_cells.has(cell):
				return false
			seen_room_cells[cell] = true
	var floor_blocks = data.get("floor_blocks", [])
	if typeof(floor_blocks) != TYPE_ARRAY:
		return false
	for fb in floor_blocks:
		if typeof(fb) != TYPE_FLOAT and typeof(fb) != TYPE_INT:
			return false
	var shift_history = data.get("shift_history", [])
	if typeof(shift_history) != TYPE_ARRAY:
		return false
	for h in shift_history:
		if typeof(h) != TYPE_DICTIONARY:
			return false
	# _load_from_dict bu alanları doğrudan float()/int() ile kendi state'ine
	# atar (bkz. aşağısı); tip yanlışsa (ör. Dictionary/Array) o dönüşüm
	# runtime hatası verip fonksiyonu yarım bırakabilir — o noktaya kadar
	# atanmış alanlar (coins, gems, ...) geri alınmaz. Bu yüzden hepsini
	# herhangi bir alanı mutasyona uğratmadan ÖNCE, burada tip olarak
	# doğruluyoruz (atomiklik: ya hepsi kabul edilir ya hiçbiri).
	var numeric_fields := ["coins", "gems", "xp", "floors", "shift_end_unix",
		"pending_income", "last_sim_unix", "quest_index", "stat_shifts",
		"stat_collects", "stat_collected_total", "stat_cleans", "prestige_level",
		"prestige_points", "star_earned",
		"next_room_id", "last_shift_hours", "daily_streak", "last_daily_claim_day",
		"poke_day", "poke_count", "staff_tier", "boost_end_unix", "boost_mult",
		"permanent_income_mult"]
	for field in numeric_fields:
		var val = data.get(field)
		if val == null:
			continue
		if typeof(val) != TYPE_FLOAT and typeof(val) != TYPE_INT:
			return false
		if is_nan(val) or is_inf(val):
			return false
	# coins/gems/xp: negatif bir ekonomi durumu meşru oynanışta asla oluşmaz;
	# int64'ü taşıracak kadar büyük bir değer de int() dönüşümünde negatife
	# sarabilir (bkz. MAX_SAFE_ECONOMY_VALUE).
	for field in ["coins", "gems", "xp"]:
		var val = data.get(field)
		if val != null and (float(val) < 0.0 or float(val) > MAX_SAFE_ECONOMY_VALUE):
			return false
	# staff_tier geçerli aralığın (0..max_tier) dışına çıkarsa
	# staff_income_mult()/staff_cost_mult() içindeki pow() Inf üretebilir.
	# last_shift_hours yalnızca tabloda tanımlı bir süre (ya da 0) olabilir:
	# otomatik yenileme onu doğrudan kullanıyor.
	var lsh = data.get("last_shift_hours")
	if lsh != null and int(lsh) != 0 and not eco.shift_rates.has(str(int(lsh))):
		return false
	var st = data.get("staff_tier")
	if st != null and (float(st) < 0.0 or float(st) > float(eco.staff_upgrade.max_tier)):
		return false
	return true


func _load_from_dict(parsed) -> bool:
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var v := int(parsed.get("save_version", 0))
	if v < MIN_SAVE_VERSION or v > SAVE_VERSION:
		return false
	parsed = _migrate_save(parsed)
	if not _validate_save_dict(parsed):
		return false
	coins = int(parsed.get("coins", 0))
	gems = int(parsed.get("gems", 0))
	xp = int(parsed.get("xp", 0))
	floors = int(parsed.get("floors", int(eco.building.start_floors)))
	rooms = parsed.get("rooms", [])
	floor_blocks = parsed.get("floor_blocks", [])
	_next_room_id = int(parsed.get("next_room_id", rooms.size()))
	hotel_name = String(parsed.get("hotel_name", "Little Grand Hotel"))
	shift_end_unix = float(parsed.get("shift_end_unix", 0.0))
	pending_income = float(parsed.get("pending_income", 0.0))
	last_sim_unix = float(parsed.get("last_sim_unix", now()))
	quest_index = int(parsed.get("quest_index", 0))
	stat_shifts = int(parsed.get("stat_shifts", 0))
	stat_collects = int(parsed.get("stat_collects", 0))
	stat_collected_total = int(parsed.get("stat_collected_total", 0))
	stat_cleans = int(parsed.get("stat_cleans", 0))
	shift_history = parsed.get("shift_history", [])
	unlocked_achievements = parsed.get("unlocked_achievements", [])
	prestige_level = int(parsed.get("prestige_level", 0))
	prestige_points = int(parsed.get("prestige_points", 0))
	star_earned = int(parsed.get("star_earned", 1))
	# time_scale artık oyuncu seçimi değil, her zaman sabit 60.0 (kullanıcı
	# isteği: "1 dakika = 1 saat") — kaydedilmiş değer (eski ×1/×60/×3600
	# seçiminden kalma olabilir) yok sayılır.
	time_scale = 60.0
	sound_on = bool(parsed.get("sound_on", true))
	music_on = bool(parsed.get("music_on", true))
	language = String(parsed.get("language", ""))
	apply_language()
	auto_renew_hours_left = float(parsed.get("auto_renew_hours_left", 0.0))
	last_shift_hours = int(parsed.get("last_shift_hours", 0))
	daily_streak = int(parsed.get("daily_streak", 0))
	last_daily_claim_day = int(parsed.get("last_daily_claim_day", -1))
	poke_day = int(parsed.get("poke_day", -1))
	poke_count = int(parsed.get("poke_count", 0))
	staff_tier = int(parsed.get("staff_tier", 0))
	boost_end_unix = float(parsed.get("boost_end_unix", 0.0))
	boost_mult = float(parsed.get("boost_mult", 1.0))
	remove_ads = bool(parsed.get("remove_ads", false))
	permanent_income_mult = float(parsed.get("permanent_income_mult", 1.0))
	tutorial_seen = bool(parsed.get("tutorial_seen", true))
	# Çevrimdışı kazanç tavanı simulate_to() içinde uygulanır (bkz. orada).
	var pending_before := pending_income
	auto_renew_count = 0
	auto_renew_spent = 0
	# Ne kadar süre uzak kalındığı: simulate_to() last_sim_unix'i ileri
	# taşımadan ÖNCE ölçülür, yoksa her zaman 0 çıkar.
	offline_seconds = maxf(0.0, now() - last_sim_unix) if last_sim_unix > 0.0 else 0.0
	simulate_to(now())
	offline_earned = int(pending_income - pending_before)
	_check_achievements()  # yeni eklenen başarımlar için geriye dönük kontrol
	state_changed.emit()
	return true

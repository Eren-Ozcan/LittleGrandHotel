extends Node
## Firebase Analytics on Android, called through Godot's JavaClassWrapper: no native
## plugin of our own. The library comes from `android/build/build.gradle`
## (com.google.firebase:firebase-analytics), and FirebaseApp starts from the resource
## strings in `android/build/res/values/firebase.xml` (what the google-services Gradle
## plugin would generate).
##
## Collection starts off: the manifest ships `firebase_analytics_collection_enabled=false`.
## Ads (src/autoload/ads.gd) calls `set_enabled` once Google's consent flow (UMP) has an
## answer. Events logged before that are held here, not sent, and dropped if the answer
## does not allow it. On desktop and in tests everything here is a no-op.
##
## Event names follow Firebase's recommended game events where one fits (level_up,
## tutorial_begin, tutorial_complete, unlock_achievement, earn/spend_virtual_currency);
## custom names are snake_case, at most 40 characters. Every event also carries the
## hotel's level, star rating and prestige level.

const MAX_QUEUED := 50

var _analytics: Object = null
var _bundle_class: Object = null
var _decided := false
var _enabled := false
var _queue: Array = []


func _ready() -> void:
	if OS.get_name() != "Android":
		return
	var runtime := Engine.get_singleton("AndroidRuntime")
	if runtime == null:
		return
	var analytics_class: Object = JavaClassWrapper.wrap("com.google.firebase.analytics.FirebaseAnalytics")
	_bundle_class = JavaClassWrapper.wrap("android.os.Bundle")
	if analytics_class == null or _bundle_class == null:
		push_warning("Firebase Analytics is not in this build")
		return
	_analytics = analytics_class.getInstance(runtime.getApplicationContext())
	Game.leveled_up.connect(func(new_level: int): track("level_up", {"level": new_level, "character": "hotel"}))
	Game.quest_completed.connect(func(q: Dictionary): track("quest_complete", {"quest_id": String(q.get("id", ""))}))
	Game.achievement_unlocked.connect(func(a: Dictionary): track("unlock_achievement", {"achievement_id": String(a.get("id", ""))}))
	IAP.purchase_result.connect(func(product_id: String, success: bool):
		track("iap_purchase" if success else "iap_fail", {"product_id": product_id}))


## The consent answer: true lets events go out; may be called again if it changes.
func set_enabled(on: bool) -> void:
	_decided = true
	_enabled = on and _analytics != null
	if _analytics == null:
		_queue.clear()
		return
	_analytics.setAnalyticsCollectionEnabled(on)
	if on:
		for e in _queue:
			_send(e[0], e[1])
	_queue.clear()


## Logs one event. Values: int, float, bool (sent as 0/1) or anything else as text.
func track(event_name: String, params: Dictionary = {}) -> void:
	if _analytics == null:
		return
	var full := params.duplicate()
	full["hotel_level"] = Game.level()
	full["stars"] = Game.star_rating()
	full["prestige_level"] = Game.prestige_level
	if not _decided:
		if _queue.size() < MAX_QUEUED:
			_queue.append([event_name, full])
		return
	if _enabled:
		_send(event_name, full)


func _send(event_name: String, params: Dictionary) -> void:
	var bundle: Object = _bundle_class.Bundle()
	for key in params:
		var value = params[key]
		match typeof(value):
			TYPE_INT:
				bundle.putLong(String(key), value)
			TYPE_FLOAT:
				bundle.putDouble(String(key), value)
			TYPE_BOOL:
				bundle.putLong(String(key), 1 if value else 0)
			_:
				bundle.putString(String(key), str(value))
	_analytics.logEvent(event_name, bundle)

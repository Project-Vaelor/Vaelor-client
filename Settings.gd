extends Node

const CONFIG_PATH = "user://settings.cfg"
const DEFAULT_SERVER_URL = "http://localhost:8080"

var config = ConfigFile.new()
var server_url: String = DEFAULT_SERVER_URL

func _ready() -> void:
	load_settings()

func load_settings() -> void:
	var err = config.load(CONFIG_PATH)
	if err == ERR_FILE_NOT_FOUND:
		save_settings()
		return
	elif err != OK:
		push_warning("Не удалось загрузить конфиг (код ошибки: %d)" % err)
		return

	var loaded := str(config.get_value("network", "server_url", server_url)).strip_edges()
	var result := validate_server_url(_normalize_legacy_local(loaded))
	if bool(result.get("ok", false)):
		server_url = str(result.get("url", DEFAULT_SERVER_URL))
	else:
		server_url = DEFAULT_SERVER_URL
		save_settings()

func save_settings() -> void:
	config.set_value("network", "server_url", server_url)
	config.save(CONFIG_PATH)

func validate_server_url(value: String) -> Dictionary:
	var raw := value.strip_edges()
	if raw == "":
		return {"ok": false, "error": "Адрес сервера не может быть пустым"}
	var sep := raw.find("://")
	if sep <= 0:
		return {"ok": false, "error": "Укажите схему явно: http:// или https://"}
	var scheme := raw.substr(0, sep).to_lower()
	var rest := raw.substr(sep + 3)
	if scheme == "ws":
		scheme = "http"
	elif scheme == "wss":
		scheme = "https"
	elif scheme != "http" and scheme != "https":
		return {"ok": false, "error": "Поддерживаются только http:// и https:// (а также ws:// и wss://)"}
	while rest.ends_with("/"):
		rest = rest.substr(0, rest.length() - 1)
	if rest == "":
		return {"ok": false, "error": "Не указан хост сервера"}
	if rest.contains("/") or rest.contains("?") or rest.contains("#") or rest.contains(" "):
		return {"ok": false, "error": "Адрес должен быть вида scheme://host[:port] без пути"}

	var host := rest
	var port_text := ""
	if rest.begins_with("["):
		var close := rest.find("]")
		if close < 0:
			return {"ok": false, "error": "Некорректный IPv6-адрес"}
		host = rest.substr(1, close - 1)
		if close + 1 < rest.length():
			if rest[close + 1] != ":":
				return {"ok": false, "error": "Некорректный порт"}
			port_text = rest.substr(close + 2)
		if not _valid_ipv6_host(host):
			return {"ok": false, "error": "Некорректный IPv6-адрес"}
		host = "[" + host.to_lower() + "]"
	else:
		var first_colon := rest.find(":")
		if first_colon >= 0:
			if rest.find(":", first_colon + 1) >= 0:
				return {"ok": false, "error": "IPv6-адрес укажите в квадратных скобках"}
			host = rest.substr(0, first_colon)
			port_text = rest.substr(first_colon + 1)
		if not _valid_hostname(host):
			return {"ok": false, "error": "Некорректный адрес хоста"}
		host = host.to_lower()

	var port := -1
	if port_text != "":
		if not port_text.is_valid_int():
			return {"ok": false, "error": "Порт должен быть числом от 1 до 65535"}
		port = int(port_text)
		if port < 1 or port > 65535:
			return {"ok": false, "error": "Порт должен быть числом от 1 до 65535"}

	var url := "%s://%s" % [scheme, host]
	if port > 0:
		url += ":%d" % port
	var warning := ""
	if scheme == "http" and not _is_local_host(host):
		warning = "Небезопасно: трафик и токен передаются открыто по http://. Используйте https://."
	return {"ok": true, "url": url, "warning": warning, "insecure": warning != ""}

func set_server_url(value: String) -> Dictionary:
	var result := validate_server_url(value)
	if not bool(result.get("ok", false)):
		return result
	server_url = str(result.get("url", DEFAULT_SERVER_URL))
	save_settings()
	return result

func is_insecure_server_url() -> bool:
	var result := validate_server_url(server_url)
	return bool(result.get("insecure", false))

func get_http_base_url() -> String:
	return server_url

func build_http_url(path: String) -> String:
	var clean_path := path
	if not clean_path.begins_with("/"):
		clean_path = "/" + clean_path
	return server_url + clean_path

func get_ws_url() -> String:
	var scheme := "wss" if server_url.begins_with("https://") else "ws"
	var sep := server_url.find("://")
	var authority := server_url
	if sep >= 0:
		authority = server_url.substr(sep + 3)
	return "%s://%s/ws" % [scheme, authority]

func _normalize_legacy_local(value: String) -> String:
	if value.contains("://"):
		return value
	var host := value
	var colon := host.rfind(":")
	if colon > 0 and not host.begins_with("["):
		host = host.substr(0, colon)
	if _is_local_host(host):
		return "http://" + value
	return value

func _is_local_host(host: String) -> bool:
	var h := host.to_lower()
	if h.begins_with("[") and h.ends_with("]"):
		h = h.substr(1, h.length() - 2)
	return h == "localhost" or h == "::1" or h == "127.0.0.1" or h.begins_with("127.")

func _valid_hostname(host: String) -> bool:
	if host == "" or host.length() > 253:
		return false
	if host.begins_with(".") or host.ends_with(".") or host.contains(".."):
		return false
	for i in host.length():
		var code := host.unicode_at(i)
		var is_alpha := (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122)
		var is_extra := code == 45 or code == 46 or code == 95
		if not is_alpha and not is_extra:
			return false
	return true

func _valid_ipv6_host(host: String) -> bool:
	if host == "" or not host.contains(":"):
		return false
	for i in host.length():
		var code := host.unicode_at(i)
		var is_hex := (code >= 48 and code <= 57) or (code >= 65 and code <= 70) or (code >= 97 and code <= 102)
		if not is_hex and code != 58 and code != 46:
			return false
	return true

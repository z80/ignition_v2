class_name VillageRoster
extends RefCounted
## V1: deterministic roster planning, separate from the active crowd (V7).
## IDs are relative model stems. Names are local to a settlement, never asset keys.

const Catalogue := preload("res://world/residents/village_catalogue.gd")
const TEMPERATE := {"English": 20, "American": 15, "German": 20, "Slavic": 20, "French": 10, "European": 10, "Nordic": 5}
# The final 10% is shared by the other four pools.
const COLD := {"Nordic": 65, "Slavic": 15, "German": 10, "English": 3, "American": 3, "French": 2, "European": 2}
const FOX := {"Japanese": 100}
const NAMES := {
	"English": {
		"f": "Charlotte Amelia Lucy Elizabeth Harriet Beatrice Alice Florence Matilda Eleanor Emily Daisy Grace Hannah Lily Olivia Poppy Rose Ivy Abigail Sophie Evelyn Imogen Holly Ruby Victoria Willow",
		"m": "William George Oliver Arthur Edward Henry Thomas James Harry Oscar Jack Peter Andrew Charles Joseph Alistair Frederick Alfred Albert Lewis Christopher Jacob Ben Daniel Isaac Rupert Elliot",
	},
	"American": {
		"f": "Ashley Madison Hailey Brooke Scarlett Taylor Addison Avery Savannah Harper Tiffany Morgan Riley Brooklyn Whitney Piper Kennedy Paisley Reagan Sydney Emery Mackenzie Kendall Sierra Alexis Kelsey Lauren",
		"m": "Tyler Logan Mason Cooper Ethan Austin Wyatt Hunter Jackson Carter Dylan Blake Scott Cole Parker Miles Caleb Brandon Justin Carson Easton Wesley Ryan Colton Hudson Landon Chase",
	},
	"German": {
		"f": "Heidi Greta Annika Frieda Liesel Johanna Marlene Anke Ines Hilde Helene Gisela Katja Ursula Lena Petra Elke Silke Luise Birgit Anja Claudia Karin Stefanie Dorothea Theresa Jutta",
		"m": "Hans Klaus Friedrich Heinrich Wolfgang Otto Felix Dieter Fritz Lukas Karl Ludwig Rainer Uwe Bruno Stefan Matthias Fabian Jürgen Dietrich Kurt Florian Lars Emil Leon Martin Wilhelm",
	},
	"Slavic": {
		"f": "Elena Katya Zofia Mila Tatiana Natalia Vera Daria Irina Ivana Ana Alina Olga Svetlana Oksana Yana Zlata Ludmila Galina Zuzana Lenka Danica Hana Milena Irena Katarina Nina Nadia Marta Maja",
		"m": "Anton Pavel Viktor Dmitri Stefan Jan Luka Milan Tomasz Alexei Nikolai Ivan Vladimir Boris Yuri Igor Vojtěch Roman Petar Andrei Piotr Aleksandar Ilya Sergei Radek Kamil Marek Oleg Filip Dusan",
	},
	"French": {
		"f": "Camille Amélie Sophie Juliette Isabelle Claire Louise Élise Manon Léa Jeanne Céline Aline Lucie Alice Chloé Sandrine Margot Gisèle Colette Marie Delphine Noémie Aurélie Élodie",
		"m": "Pierre Louis Henri Antoine Luc Étienne Marc Jean Jacques Paul Alain Jules Théo Claude Rémi Émile Nicolas Marcel Guillaume Mathieu Vincent Armand Hugo Sébastien Pascal",
	},
	"European": {
		"f": "Lucia Isabella Sofia Giulia Alba Bianca Chiara Carla Rosa Inés Alessia Diana Elena Paola Serena Aurelia Carmen Eva Beatriz Teresa Adriana Valentina Marina Leonor Amalia",
		"m": "Marco Luca Diego Mateo Paolo Lorenzo Miguel Carlo Luis Antonio Bruno Rafael Matteo Carlos Tiago Pablo Alejandro Leo Dario Manuel Javier Enzo Pedro Hugo Nico",
	},
	"Nordic": {
		"f": "Astrid Freya Ingrid Sigrid Helga Solveig Elsa Liv Frida Annika Karin Linnea Saga Ebba Maja Alma Agnes Anni Birgit Birgitta Dagmar Edda Elin Elsie Eira Embla Freja Gunhild Hanna Hedda Hilda Ida Inga Johanna Kaisa Kirsten Laila Lene Linn Lotta Mette Minna Nora Sanna Selma Silja Siri Signe Tuva Tyra Tove Vilma Yrsa Vera Åsa Aino Asta Eivor Ronja Hilma Unni Sigrun Inger Ragnhild Runa",
		"m": "Erik Lars Sven Bjørn Leif Magnus Axel Nils Olaf Henrik Anders Gunnar Emil Einar Arvid Aksel Anders-Erik Arne Asger Aslak Bo Bjarne Carl Dag Edvard Elias Eskil Finn Fredrik Frode Harald Ivar Jens Johan Karl Knut Kristian Mats Mikkel Niels Olav Oskar Otto Per Ragnar Rolf Rune Sören Sten Stig Thor Torsten Ulf Viggo Ville Yngve Åke Aapo Eero Heikki Lauri Mika Olli Pekka Tuomas",
	},
	"Japanese": {
		"f": "Akane Sakura Hikari Yuki Shiori Aiko Haruka Nanami Ayame Sayuri Momoka Hotaru Mizuki Hana Rin Kaede Hina Nao Saki Koharu Sumire Aoi Aya Ayaka Emi Emiko Eri Fumiko Haruna Honoka Ichika Kaori Kana Kirara Kiyomi Kokoro Kyoko Madoka Mai Maki Mana Manami Mari Mayu Mei Miki Mina Minami Mio Misaki Mitsuki Miyu Miyuki Momoko Nagisa Nana Natsuki Noa Noriko Rena Riko Rina Rio Risa Rumi Saori Satomi Shizuka Sora Suzu Takako Tomoko Wakana Yui Yuka Yuko Yuna Yuri Akiko Asuka Chihiro Eriko Haruhi Hitomi Junko Kanako Kazumi Kiko Kotone Kumiko Mami Mariko Miku Natsumi Reina Sachiko Tsubaki Yumi Yumiko Yuzuki Akari Chika Kaoru Airi Hinata Kanna Minori Fuka Nozomi Sayaka Shizuku Hiyori Kanon Asami Chiyo Harumi Yoko",
		"m": "Ren Haru Kaito Hiro Kenji Daichi Akira Takumi Itsuki Riku Hayato Minato Yamato Yuto Haruto Sota Satoshi Ryota Daisuke Hiroshi Shinji Yuta Kenta Masato Taro Yusuke Takashi Haruki Taichi Naoki Kazuki Makoto Isamu Ken Kazuya Shota Toma Jun Koki Koji Ryo Takuya Hajime Sora Sho Akito Eiji Kazuhiro Haruaki Noboru",
	},
}


static func _stream(village_seed: int, purpose: String) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([village_seed, purpose])
	return rng


static func _shuffle(items: Array, rng: RandomNumberGenerator) -> void:
	# Array.shuffle uses shared game randomness. Never consume it during selection.
	for i in range(items.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var item: Variant = items[i]
		items[i] = items[j]
		items[j] = item


static func _select(village_seed: int, fox: bool, include_planned: bool) -> Array[String]:
	var rng := _stream(village_seed, "residents")
	var prefix := "fox/" if fox else "village/"
	var women := {}
	var men: Array[String] = []
	for id: String in Catalogue.RESIDENTS:
		var resident: Dictionary = Catalogue.RESIDENTS[id]
		if not id.begins_with(prefix) or not (resident.ready or include_planned):
			continue
		if resident.sex == "f":
			women.get_or_add(resident.hair, []).append(id)
		else:
			men.append(id)
	# Use each available female style once before repeating it. Preserve the
	# population mix by shuffling the sex slots, not the resulting style order.
	var candidates: Array[String] = []
	while not women.is_empty():
		var styles := women.keys()
		_shuffle(styles, rng)
		for style in styles:
			var group: Array = women[style]
			candidates.append(group.pop_at(rng.randi_range(0, group.size() - 1)))
			if group.is_empty():
				women.erase(style)
	var order := men.duplicate()
	order.resize(order.size() + candidates.size())
	_shuffle(order, rng)
	var next := 0
	for i in order.size():
		if order[i].is_empty():
			order[i] = candidates[next]
			next += 1
	return order


static func _names(weights: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var lists := {}
	for region in weights:
		lists[region] = {}
		for sex in ["f", "m"]:
			var names := Array(String(NAMES[region][sex]).split(" ", false))
			_shuffle(names, rng)
			lists[region][sex] = names
	return lists


static func _pick_name(sex: String, lists: Dictionary, weights: Dictionary, used: Dictionary,
		rng: RandomNumberGenerator) -> Dictionary:
	var total := 0
	for region in weights:
		var names: Array = lists[region][sex]
		# Some names occur in more than one region or in both sex lists.
		while not names.is_empty() and used.has(String(names.back()).to_lower()):
			names.pop_back()
		if not names.is_empty():
			total += int(weights[region])
	if total == 0:
		return {}
	var pick := rng.randi_range(1, total)
	for region in weights:
		var names: Array = lists[region][sex]
		if not names.is_empty():
			pick -= int(weights[region])
			if pick <= 0:
				var given: String = names.pop_back()
				used[given.to_lower()] = true
				return {"name": given, "region": region}
	return {}


## The summer model can be inspected before its winter partner is built.
## Only complete pairs enter the default roster.
static func outfit_path(id: String, winter: bool, coat := "") -> String:
	var entry: Dictionary = Catalogue.RESIDENTS.get(id, {})
	if entry.is_empty() or not (entry.ready if winter else entry.summer_ready):
		return ""
	var suffix := ""
	if winter:
		suffix = "_winter"
		if not coat.is_empty() and coat != entry.coats[0]:
			if coat not in entry.coats:
				return ""
			suffix += "_" + coat
	return Figure.FOLDER + id + suffix + ".glb"


## Parade only. Keep the name assignment from a single sample village but
## group identical hairstyles together to compare the different residents.
static func preview_group(sex: String, village_seed := 42, fox := false) -> Array[Dictionary]:
	var groups := {}
	for person in build(village_seed, false, fox, Catalogue.RESIDENTS.size()):
		if person.sex == sex:
			groups.get_or_add(person.hair, []).append(person)
	var people: Array[Dictionary] = []
	var styles := groups.keys()
	styles.sort()
	for hair in (Catalogue.HAIRSTYLES if sex == "f" else styles):
		people.append_array(groups.get(hair, []))
	return people


## Pass the actual village climate, never the wardrobe override. No global RNG,
## scene nodes or player saves are read. Use include_planned only for previews/tests.
static func build(village_seed: int, cold: bool, fox: bool, count: int,
		include_planned := false) -> Array[Dictionary]:
	var roster: Array[Dictionary] = []
	if count <= 0:
		return roster
	var order := _select(village_seed, fox, include_planned)
	var weights := FOX if fox else (COLD if cold else TEMPERATE)
	var rng := _stream(village_seed, "first names")
	var lists := _names(weights, rng)
	var used := {}
	# Evenly rotate the three cuts in any prefix of the female fox roster.
	var fox_cut := posmod(village_seed, Figure.FOX_CUTS.size())
	for i in mini(count, order.size()):
		var id := order[i]
		var entry: Dictionary = Catalogue.RESIDENTS[id]
		var chosen := _pick_name(entry.sex, lists, weights, used, rng)
		if chosen.is_empty():
			push_error("Not enough unique village first names for " + id)
			return []
		var coats: Array = entry.coats
		var coat: String = coats[posmod(hash([village_seed, "coat", id]), coats.size())]
		if fox and entry.sex == "f":
			coat = Figure.FOX_CUTS[fox_cut]
			fox_cut = (fox_cut + 1) % Figure.FOX_CUTS.size()
		roster.append({
			"id": id, "model": entry.model, "name": chosen.name, "region": chosen.region,
			"sex": entry.sex, "hair": entry.hair, "coat": coat, "ready": entry.ready,
			"summer": outfit_path(id, false), "winter": outfit_path(id, true, coat),
		})
	return roster

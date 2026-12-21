#= include ./lib/html5slider.js
#= include ./lib/sha1.js
#= include ./lib/chatbot.js
#= include ./lib/unidecode.js
#= include ./lib/profanity.coffee
#= include ./lib/idbstore.js

#= include ../shared/lib/sample.coffee
#= include ../shared/taxonomy.coffee
#= include ../shared/lib/removeDiacritics.js
#= include ../shared/lib/levenshtein.js
#= include ../shared/lib/porter.js
#= include ../shared/lib/syllable.coffee
#= include ../shared/names.coffee
#= include ../shared/checker2.coffee


Questions = new IDBStore {
	dbVersion: 22,
	storeName: 'questions',
	keyPath: 'qid',
	autoIncrement: false,
	indexes: [
		{ name: 'tags', keyPath: 'tags', unique: false, multiEntry: true },
		{ name: 'type', keyPath: 'type', unique: false },
		{ name: 'category', keyPath: 'category', unique: false },
		{ name: 'difficulty', keyPath: 'difficulty', unique: false },
		{ name: 'seen', keyPath: 'seen', unique: false },
		{ name: 'inc_random', keyPath: 'inc_random', unique: false },
		{ name: 'year', keyPath: 'year', unique: false },
		{ name: 'tournament', keyPath: 'tournament', unique: false },
		{ name: 'answer', keyPath: 'answer', unique: false },
		{ name: 'bookmarked', keyPath: 'bookmarked', unique: false },
		{ name: 'modified', keyPath: 'modified', unique: false },
		{ name: 'add_time', keyPath: 'add_time', unique: false },
		{ name: 'search_order', keyPath: ['bookmarked', 'modified']},
		{ name: 'bookmark_order', keyPath: ['bookmarked', 'inc_random']},
		{ name: 'type_difficulty_category_inc', keyPath: ['type', 'difficulty', 'category', 'inc_random']},
		{ name: 'type_difficulty_category', keyPath: ['type', 'difficulty', 'category']},
		{ name: 'type_difficulty', keyPath: ['type', 'difficulty'] }
	],
	onStoreReady: ->
		Questions.ready = true
		# console.log 'store is ready for bidnezz'
		prune_incomplete_questions()
		dispose_retrieval_queue()
		
		import_legacy_bookmarks()

		update_storage_stats (total) ->
			if total > 20
				$("#whale").fadeIn()
				render_search()
			else
				setTimeout ->
					$("#whale").fadeIn()
					render_search()
				, 1000 * 10
			setTimeout check_import_external, 1000
}



prune_incomplete_questions = ->
	return if prune_incomplete_questions.done
	prune_incomplete_questions.done = true
	Questions.iterate (item, cursor) ->
		return unless item
		cursor.delete() unless item.answer
	, {
		writeAccess: true
		onError: handle_db_error
	}

fisher_yates = (i) ->
	return [] if i is 0
	arr = [0...i]
	while --i
		j = Math.floor(Math.random() * (i+1))
		[arr[i], arr[j]] = [arr[j], arr[i]] 
	arr


check_import_external = ->
	Questions.count (unread) ->
		# Keep a modest rolling offline buffer rather than synchronously writing the
		# entire corpus into IndexedDB. Chunks are deterministic mixtures, so even a
		# partial cache is representative; normal play keeps the buffer replenished.
		if unread < 2500
			import_external()
		setTimeout check_import_external, 1000 * 20
		
	, { keyRange: Questions.makeKeyRange({upper: 0}), index: 'seen' }

import_external = ->
	unless localStorage.sample_urls3
		expanded = []
		for sample in protobowl_config.samples
			shorthand_regex = /\{(\d+)\-(\d+)\}/
			shorthand = sample.match(shorthand_regex)
			if shorthand
				for i in [+shorthand[1]..+shorthand[2]]
					expanded.push sample.replace(shorthand_regex, i)
			else
				expanded.push sample

		localStorage.sample_urls3 = JSON.stringify(expanded[i] for i in fisher_yates(expanded.length))
	
	# each question packet has 1000
	samples = JSON.parse(localStorage.sample_urls3)
	url = samples.shift()
	localStorage.sample_urls3 = JSON.stringify(samples)
	if url
		load_sample url


import_question = (question) ->
	Questions.get question.qid, (existing) ->
		return if existing?.answer
		if existing
			question.seen = existing.seen || question.seen
			question.bookmarked = existing.bookmarked || question.bookmarked
			question.inc_random = existing.inc_random || question.inc_random
			question.add_time = existing.add_time if existing.add_time
		Questions.put question, (f) ->
			return
		, handle_db_error
	, handle_db_error


load_sample = (url, cb = ->) ->
	$.ajax {
		url: url,
		cache: true,
		dataType: 'script',
		success: ->
			console.log 'importing samples from url', url
			import_batch()
	}

import_batch = ->
	any_progress = false
	for i in [0...75]
		row_found = false
		for key, val of QUESTION_DB
			question = null
			if val?.questions and val?.fields
				row = val.questions.shift()
				if row
					question = {}
					for field, field_index in val.fields
						question[field] = row[field_index]
			else if val?.shift
				question = val.shift()

			continue unless question
			raw_id = question._id
			qid = question.qid || question.id || (if raw_id and raw_id.$oid then raw_id.$oid else raw_id)
			continue unless qid and question.question and question.answer
			import_question {
				qid,
				answer: question.answer,
				category: question.category,
				subcategory: question.subcategory || '',
				alternate_subcategory: question.alternate_subcategory || '',
				difficulty: question.difficulty,
				packet_difficulty: question.packet_difficulty || question.difficulty,
				difficulty_number: question.difficulty_number,
				inc_random: Math.random(),
				seen: 0,
				bookmarked: 0,
				modified: Date.now() - 1000 * 60 * 60 * 24 * 365 * 10,
				num: question.num,
				question: question.question,
				round: question.round,
				tournament: question.tournament,
				type: question.type || 'qb',
				year: question.year
			}
			row_found = true
			any_progress = true
			break
		break unless row_found
	if any_progress
		setTimeout import_batch, 50



$(window).resize ->
	$("#bookmarks").css('min-height', $(window).height() - 70)

update_question_cache = (question)->
	if typeof question is 'undefined'
		# The server deliberately redacts live answers. Do not poison the offline
		# cache with those incomplete rows; the full question can be imported later.
		return unless room.answer
		question = {
			qid: room.qid,
			question: room.question, 
			answer: room.answer,
			category: room.info.category, 
			subcategory: room.info.subcategory || '',
			alternate_subcategory: room.info.alternate_subcategory || '',
			round: room.info.round,
			tournament: room.info.tournament, 
			year: room.info.year, 
			seen: 1,
			difficulty: room.info.difficulty,
			packet_difficulty: room.info.packet_difficulty || room.info.difficulty,
			difficulty_number: room.info.difficulty_number,
			inc_random: 1 + Math.random(),
			add_time: Date.now(),
			bookmarked: 0,
			modified: Date.now()
		}
		Questions.put question, (f) ->
			# console.log 'saved question', f
			return
		, handle_db_error
	else
		question.seen++
		question.inc_random += (1 + Math.random())
		
		question.question = room.question
		question.answer = room.answer if room.answer
		question.category = room.info.category
		question.subcategory = room.info.subcategory || question.subcategory || ''
		question.alternate_subcategory = room.info.alternate_subcategory || question.alternate_subcategory || ''
		question.round = room.info.round
		question.difficulty = room.info.difficulty
		question.packet_difficulty = room.info.packet_difficulty || question.packet_difficulty || question.difficulty
		question.difficulty_number = room.info.difficulty_number || question.difficulty_number

		Questions.put question, (f) ->
			# console.log 'updated question', f
			return
		, handle_db_error


handle_db_error = (e) ->
	console.error e

save_question = (question) ->
	# Questions.get question.qid, (e) ->
	# 	return unless typeof e is 'undefined'
	# 	console.log 'saving question'
	Questions.put question, (f) ->
		# console.log 'saved question', f
		return
	, handle_db_error
	# , handle_db_error


# this piece of code will be deprecated the moment it's released
# and therefore could be removed shortly afterwards
import_legacy_bookmarks = ->
	bookmarks = []
	try
		bookmarks = JSON.parse(localStorage.bookmarks)
	for question in bookmarks || []
		question.bookmarked = 1
		question.modified = Date.now()
		save_question question
	delete localStorage.bookmarks


# bookmarks_loaded = false
# load_bookmarked_questions = ->
# 	return if bookmarks_loaded
# 	bookmarks_loaded = true

	bookmarks = []
	try
		bookmarks = JSON.parse(localStorage.bookmarks)
	for question in bookmarks || []
		continue if question.qid is room.qid
		bundle = create_bundle(question)
		bundle.find('.readout').hide()
		$('#bookmarks').prepend bundle

# 	cutoff = 10

# 	$('#bookmarks .bundle').slice(cutoff).hide()

# 	update_visibility()
	


render_search = ->
	box = $("#whale input")
	query = new RegExp(box.val().split(/\ ?\,\ ?/).map(RegExp.quote).join('.*'), 'i')
	
	if box.data('paginate-query') isnt box.val()
		box.data('paginate-num', 1)
		box.data('paginate-keys', [])
		box.data('paginate-query', box.val())

	MAX_RESULTS = 10
	match_count = 0
	query_string = $("#whale input").val()
	
	$("#bookmarks .booktop").remove()
	# $('#bookmarks .pager').slideUp 'fast', ->
	# 	$(this).remove()

	last_cursor = $("<span>").addClass('booktop').prependTo("#bookmarks")
	finish_query = (paginate = false) ->
		last_cursor.nextAll('.bundle').slideUp()
		last_cursor.nextAll('.bundle').find('.readout').slideUp()

		# do some cleanup so that the number of crap things is never too much
		# if $("#bookmarks .bundle:hidden").length > 2 * MAX_RESULTS
		# 	$("#bookmarks .bundle:hidden").slice(-MAX_RESULTS).remove()

		setTimeout ->
			if $("#bookmarks .bundle:visible").length < 5
				$("#bookmarks .bundle:visible:not(:first) .readout").slideUp()
				$("#bookmarks .bundle:visible:first .readout").slideDown()
		, 1000

		pager = $("<ul>").addClass('pager')
		prevlink = $("<a href='#'>&larr; Previous</a>").click ->
			return false if $(this).parent().hasClass('disabled')
			box.data('paginate-num', page_num - 1)
			# $("#bookmarks .bundle").slideUp()
			render_search()
			return false

		pager.append($("<li class='previous'>").toggleClass('disabled', !box.data('paginate-keys')[page_num-1]).append(prevlink))
		pager.append($("<li>").addClass('page-num').text("Page #{page_num}"))
		nextlink = $("<a href='#'>Next &rarr;</a>").click ->
			return false if $(this).parent().hasClass('disabled')
			box.data('paginate-num', page_num + 1)
			# $("#bookmarks .bundle").slideUp()
			render_search()
			return false
		pager.append($("<li class='next'>").toggleClass('disabled', !box.data('paginate-keys')[page_num]).append(nextlink))
		

		if $('#bookmarks .pager').length
			$('#bookmarks .pager').slice(1).remove()
			$('#bookmarks .pager').replaceWith(pager)
		else
			$("#bookmarks").append(pager.hide())
			pager.fadeIn()

	page_num = box.data('paginate-num')
	search_options = {
		index: 'search_order',
		order: 'DESC'
		onEnd: ->
			finish_query()
			# console.log 'query is over'
		onError: (err) ->
	}
	if box.data('paginate-num') > 1
		search_options.keyRange = Questions.makeKeyRange {
			upper: box.data('paginate-keys')[box.data('paginate-num') - 1]
		}
		# console.log search_options.keyRange, 'asdfoasdjfioajsdfoijasdf'
	$("#bookmarks .matched").removeClass('matched')
	Questions.iterate (item, cursor, tranny) ->
		return unless item
		if $("#whale input").val() isnt query_string
			tranny.abort()
			finish_query()
		else if match_count >= MAX_RESULTS
			tranny.abort()
			box.data('paginate-keys')[page_num] = [item.bookmarked, item.modified]
			finish_query()

			
		else
			# console.log item
			active_answer = strip_answer_directives(room.answer || '')
			item_answer = strip_answer_directives(item.answer || '')
			compact_active = compact_answer_text(active_answer)
			compact_item = compact_answer_text(item_answer)
			same_answer = compact_active and compact_active is compact_item
			if active_answer and item_answer and not same_answer
				same_answer = !!(checkAnswer(active_answer, item.answer, item.question) or checkAnswer(item_answer, room.answer, room.question))
			is_match = JSON.stringify(item).match(query) and room.qid isnt item.qid and not same_answer
			if is_match
				match_count++
			if $("#bookmarks .qid-#{item.qid}").length
				if is_match
					last_cursor = $("#bookmarks .qid-#{item.qid}")
						.insertAfter(last_cursor)
						.slideDown()
						.addClass('matched')
				else
					$("#bookmarks .qid-#{item.qid} .readout").slideUp()
					$("#bookmarks .qid-#{item.qid}").addClass('hiding').slideUp ->
						$(this).remove()

					$('#bookmarks .pager').slideUp 'fast', ->
						$(this).remove()

			else
				if is_match
					$('#bookmarks .bundle:not(.matched):not(.hiding)').eq(0).addClass('hiding').slideUp ->
						$(this).remove()

					bundle = create_bundle(item)
					bundle.find('.readout').hide()
					last_cursor = bundle
						.hide()
						.insertAfter(last_cursor)
						.slideDown()
						.addClass('matched')
					update_visibility()

	, search_options


$("#whale input").keydown (e) ->
	if e.keyCode is 27
		$("#whale input").val('')


$("#whale input").keyup (e) ->
	return unless Questions.ready
	text = $("#whale input").val()
	if $("#whale input").data('last-text') isnt text
		render_search()
		$("#whale input").data('last-text', text)

update_storage_stats = (cb) ->
	return unless Questions.ready

	Questions.count (total_count) ->
		Questions.count (bookmark_count) ->
			if bookmark_count
				$('#whale .status').text "#{bookmark_count} bookmarks"
			else
				$('#whale .status').text ""
			$('#whale .status').attr 'title', "#{total_count} searchable questions"
			cb?(total_count)

		, { keyRange: Questions.makeKeyRange({lower: 1}), index: 'bookmarked' }
	

dispose_retrieval_queue = ->
	return unless Questions.ready
	tranny = retrieval_queue.shift()
	# console.log 'tranny', tranny
	return unless tranny
	[qid, cb] = tranny
	Questions.get qid, cb, handle_db_error
	if retrieval_queue.length
		dispose_retrieval_queue()

# setTimeout load_bookmarked_questions, 100

# save_question({id: room.qid, question: room.question, category: room.info.category, tournament: room.info.tournament, year: room.info.year, difficulty: room.info.difficulty})

cache_frame = null
cache_listeners = []

cache_status = (status) ->
	if status isnt 'Error'
		$("#cachestatus").text status
	
	if status in ['Updated', 'Error']
		for cb in cache_listeners
			try
				cb(status == 'Error') 
		cache_listeners = []

	if status is 'Updated'
		me.verb 'upgraded to a new version of Protobowl'
		render('update').insertAfter('.buttonbar').hide().slideDown()

		if protobowl_config?.development
			location.reload()


cache_update = (cb) ->
	return unless window.applicationCache?
	cache_listeners.push cb if cb
	if cache_frame
		cache_frame.postMessage 'CacheUpdate', '*'
	else if cache_listeners.length
		cache_status 'Error'

initialize_cache = ->
	window.addEventListener "message", (evt) ->
		if typeof evt.data is 'string' and evt.data.slice(0, 12) == "CacheStatus:"
			cache_status evt.data.slice(12)
	
	frame = document.createElement('iframe')
	$(frame)
		.hide()
		.attr('src', (protobowl_config?.origin || '/') + 'cacher.html')
		.appendTo('body')

	cache_frame = frame.contentWindow

initialize_cache() if applicationCache?

updater_socket = null

connect_updater = ->
	updater_socket = new WebSocket("ws://localhost:#{protobowl_config.dev_port || 5577}")

	updater_socket.onopen = ->
		# $('.show-updater').fadeIn()
		$('.show-updater').disable(false)
		console.log "updater websocket connection is open"
	
	updater_socket.onmessage = (e) ->
		console.log 'got signal for new update', e.data

		cache_update (error) ->
			if error
				createAlert("Update Failure!", "Some part of the application update process has failed. This might happen if the static file server is not running. ")
					.addClass('alert-error')
					.insertAfter('.buttonbar')
			
	updater_socket.onclose = ->
		# console.log 'updater socket was closed'
		$('.show-updater').disable()
		setTimeout connect_updater, 1000



if protobowl_config?.development and window.WebSocket
	connect_updater()


recent_rooms = ->
	rooms = []
	for i in [0...localStorage.length]
		try
			key = localStorage.key(i)
			if key.slice(0, 5) == "room-"
				rooms.push JSON.parse(localStorage[key])
	rooms = rooms.sort (b, a) -> a.archive_time - b.archive_time
	blacklist = ['lobby', 'msquizbowl', 'hsquizbowl', 'temporary', 'offline.html', 'test.html', 'stalkermode', 'bookmarks']
	rooms = (room.name for room in rooms when room.name not in blacklist and !/^private/.test(room.name))
	if rooms.length > 0
		$('.recent-rooms').append $("<li>").addClass('divider')
		for i in [0...rooms.length]
			name = rooms[i]
			if i < 3
				link = $('<a>').attr('href', '/' + name)
				name = name.replace(/-/g, ' ')
				if name.split('/').length > 1
					link.append $("<span>").addClass('roomtype').text(name.split('/')[0] + '/')
					link.append name.split('/').slice(1).join('/')
				else
					link.text(name)

				$('.recent-rooms').append $('<li>').append(link)
			else
				delete localStorage['room-' + name]



setTimeout recent_rooms, 500

# this is kind of a hack for the new static architecture
# which doesn't exactly support generating page names
# for somewhat obvious reasons
if location.pathname is '/new'
	location.href = generatePage()


offline_questions = []
count_cache = null


# load_questions = (cb) ->
# 	if offline_questions.length is 0
# 		load_sample 0, ->
# 			setTimeout cb, 100

# 	else
# 		setTimeout cb, 100



count_questions = ->
	layers = {}
	Questions.query (items) ->
		for [type, difficulty, category] in items
			layers[type] = {} unless layers[type]
			layers[type][difficulty] = {} unless layers[type][difficulty]
			layers[type][difficulty][category] = {} unless layers[type][difficulty][category]
	, {
		index: 'type_difficulty_category',
		filterDuplicates: true
	}

loading_questions = false
load_questions = (cb) ->
	if count_cache
		setTimeout cb, 100
	else if loading_questions
		setTimeout ->
			load_questions cb
		, 100
	else
		loading_questions = true
		# fraud a wait until the db is ready
		find_question 'morptasm', ->
			recursive_counts ['type', 'difficulty', 'category'], {}, (layers) ->
				count_cache = layers
				cb()


recursive_counts = (attributes, criterion, cb) ->
	# criterion_filter = (criterion) ->
	# 	matches = []
	# 	for question in offline_questions
	# 		failures = 0
	# 		for attr, val of criterion
	# 			failures++ if question[attr] isnt val
	# 		if failures is 0
	# 			matches.push question
	# 	return matches

	criterion_count = (criterion, callback) ->
		level = Object.keys(criterion).length
		if level is 0
			Questions.count (count) ->
				callback null, count
		else if level is 1
			Questions.count (count) ->
				callback null, count
			, {
				index: 'type',
				keyRange: Questions.makeKeyRange { lower: criterion.type, upper: criterion.type }
			}
		else
			# console.log [criterion.type, criterion.difficulty, criterion.category]
			# callback null, criterion_filter(criterion).length
			Questions.count (count) ->
				callback null, count
			, {
				index:  ['type', 'difficulty', 'category'].slice(0, level).join('_'),
				keyRange: Questions.makeKeyRange {
					lower: [criterion.type, criterion.difficulty, criterion.category].slice(0, level)
					upper: [criterion.type, criterion.difficulty, criterion.category].slice(0, level)
				}
			}
		# Questions.count(function(e){console.log(e)}, {index: 'tdc', keyRange: Questions.makeKeyRange({lower: ['qb','HS','Science'], upper: ['qb','HS','Science']})})

	criterion_distinct = (attribute, criterion, callback) ->
		level = Object.keys(criterion).length

		# console.log 'distinct', attribute, criterion, level
		if level is 0
			Questions.query (items) ->
				callback null, (item[attribute] for item in items)
			, {
				index: 'type'
				filterDuplicates: true
			}
		else
			Questions.query (items) ->
				# console.log 'got distinct', items, (item[attribute] for item in items)
				callback null, (item[attribute] for item in items)
			, {
				index: ['type', 'difficulty', 'category'].slice(0, level + 1).join('_'),
				filterDuplicates: true,
				keyRange: Questions.makeKeyRange {
					lower: [criterion.type, criterion.difficulty, criterion.category].slice(0, level)
				}
			}
		# attr_map = {}
		# for question in criterion_filter(criterion)
		# 	attr_map[question[attribute]] = 1
		# callback null, (x for x of attr_map)

	attribute = attributes.shift()
	inner_attribute = attributes[0]
	criterion_distinct attribute, criterion, (err, list) ->
		throw err if err
		# console.log attribute, list
		layer = {}
		next_slice = ->
			if list.length is 0
				cb layer
			else
				item = list.shift()
				# console.log 'counting', attribute, item
				criterion[attribute] = item
				criterion_count criterion, (err, count) ->
					throw err if err
					layer[item] = {count}
					if attributes.length > 0
						recursive_counts attributes.slice(0), clone_shallow(criterion), (inner) ->
							layer[item][inner_attribute] = inner
						
							distribution = {}
							distribution[id] = val.count for id, val of inner
							layer[item].sampler = new AliasMethod(distribution)
							next_slice()
					else
						next_slice()
		next_slice()

count_questions_exact = (type, difficulty, category, cb) ->
	count = 0
	min_year = if typeof room isnt 'undefined' then room.year_min else null
	max_year = if typeof room isnt 'undefined' then room.year_max else null
	Questions.iterate (item, cursor, tranny) ->
		return unless item
		count++ if item.type is type and question_matches(item, difficulty, category, min_year, max_year)
	, {
		onEnd: -> cb count
		onError: -> cb 0
	}

count_questions = (type, difficulty, category, cb) ->
	min_year = if typeof room isnt 'undefined' then room.year_min else null
	max_year = if typeof room isnt 'undefined' then room.year_max else null
	granular_difficulty = difficulty and difficulty_number_for(difficulty)? and difficulty not in ['MS', 'HS', 'College', 'Open', 'Pop Culture']
	granular_category = false
	if typeof category is 'object' and category isnt null
		granular_category = true
	else if category and parent_category(category) and canonical_category(parent_category(category)) isnt canonical_category(category)
		granular_category = true

	if min_year or max_year or granular_difficulty or granular_category
		count_questions_exact(type, difficulty, category, cb)
		return

	all_cats = get_categories(type)
	all_diffs = get_difficulties(type)
	count_sum = 0
	search_cats = [category]
	if typeof category is "object"
		search_cats = (cat for cat, count of category when count > 0)
	# console.log 'cats', search_cats
	for cat in all_cats
		for diff in all_diffs
			continue if difficulty and diff != broad_difficulty(difficulty) and diff != difficulty
			continue if difficulty and broad_difficulty(difficulty) isnt diff
			continue if category and cat not in search_cats
			
			safe_count = count_cache[type]?.difficulty[diff]?.category[cat]?.count
			# console.log 'count of ',diff, cat, safe_count
			count_sum += (safe_count || 0)

	cb(count_sum)

get_question = (type, difficulty, category, cb) ->
	# console.log 'trying to get question'
	if count_cache == null
		setTimeout ->
			get_question type, difficulty, category, cb
		, 100
		return

	# console.log 'loaded count cache'

	# unless typeof offline_questions[0] is 'object'
	# 	setTimeout ->
	# 		cb null, [], []
	# 	, 10
	# 	return

	if location.pathname is '/bookmarks'
		Questions.iterate (item, cursor, tranny) ->
			# console.log 'got item woo', item.inc_random
			item.seen++
			item.inc_random += Math.random() + 1
			Questions.put item
			tranny.abort()
			cb item, get_difficulties(type), get_categories(type)
		, {
			index: 'bookmark_order',
			order: 'ASC',
			keyRange: Questions.makeKeyRange {
				lower: [1, 0]
			}
			onEnd: ->
				cb null, get_difficulties(type), get_categories(type)
			onError: (err) ->
		}
		return


	# TODO: be smarter about the sampling, permute difficulty and categories to find respective likelihoods
	if count_cache[type]
		if !difficulty
			difficulty = count_cache[type].sampler.next()
		if !category
			category = count_cache[type].difficulty[broad_difficulty(difficulty)]?.sampler.next()
		if typeof category == 'object'
			sampler = new AliasMethod(category)
			category = sampler.next()

		selected_category = category
		index_difficulty = broad_difficulty(difficulty)
		index_category = parent_category(selected_category) || selected_category
		min_year = if typeof room isnt 'undefined' then room.year_min else null
		max_year = if typeof room isnt 'undefined' then room.year_max else null
		finished = false
		finish = (question) ->
			return if finished
			finished = true
			cb question, get_difficulties(type), get_categories(type)
		
		# console.log 'querying for', difficulty, category, type
		Questions.iterate (item, cursor, tranny) ->
			return unless item
			if item.type isnt type or item.difficulty isnt index_difficulty or item.category isnt index_category
				tranny.abort()
				finish null
				return

			if question_matches(item, difficulty, selected_category, min_year, max_year)
				item.seen++
				item.inc_random += Math.random() + 1
				Questions.put item
				tranny.abort()
				finish item
		, {
			index: 'type_difficulty_category_inc',
			order: 'ASC',
			keyRange: Questions.makeKeyRange {
				lower: [type, index_difficulty, index_category, 0]
			}
			onEnd: ->
				finish null
			onError: (err) ->
				finish null
		}

		# question_bank = offline_questions.sort((a, b) -> a._inc - b._inc)
		# question = null
		# for candidate in question_bank
		# 	if candidate.difficulty is difficulty and candidate.category is category and candidate.type is type
		# 		question = candidate
		# 		break
		# if question
		# 	question._inc += Math.random() + 1
		# setTimeout ->
		# 	cb question, get_difficulties(type), get_categories(type)
		# , 10
	else
		setTimeout ->
			cb null, get_difficulties(type), get_categories(type)
		, 10

get_difficulties = (type) ->
	available = {}
	for d of count_cache[type]?.difficulty
		available[d] = 1
	ordered = []
	for label in difficulty_order
		ordered.push label if available[label] or difficulty_number_for(label)? or label in ['MS', 'HS', 'College', 'Open', 'Pop Culture']
	for d of available
		ordered.push d unless d in ordered
	ordered

get_categories = (type, difficulty) ->
	cat_map = {}
	for d, {category} of count_cache[type]?.difficulty when !difficulty or difficulty is d or broad_difficulty(difficulty) is d
		# console.log d, a.category
		for c of category
			cat_map[c] = 1
	ordered = []
	for parent, children of category_tree
		ordered.push parent if cat_map[parent]
		for child in children
			ordered.push child
	for c of cat_map
		ordered.push c unless c in ordered
	ordered

get_parameters = (type, difficulty, cb) ->
	if count_cache == null
		setTimeout ->
			get_parameters type, difficulty, cb
		, 100
		return
	cb get_difficulties(type), get_categories(type, difficulty)
	# console.log 'got parameters and stuff', get_difficulties(type), get_categories(type, difficulty)
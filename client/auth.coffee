#= include ./lib/modernizr.js
#= include ./lib/bootstrap.js

assertion = null
auth = null

auth_cookie = (new_cookie) ->
	if new_cookie
		jQuery.cookie 'protoauth', new_cookie
	else if typeof new_cookie isnt 'undefined'
		jQuery.cookie 'protoauth', ''
	
	try
		[pseudo_hmac, cookie_base] = jQuery.cookie('protoauth').split('&')
		auth = JSON.parse(decodeURIComponent(cookie_base))
	catch e
		auth = null

	$("body").toggleClass "authenticated", !!auth

	if $("#userinfo").is(":hidden") or !!auth == $("#user").is(":hidden")
		# if auth is different from presented state
		$("#userinfo").fadeOut 'normal', ->
			if auth
				$("#signin").hide()
				$('.user-name').text(auth.email)
				$("#user").show()
				$("#userinfo").fadeIn()
			else
				$("#signin").show()
				$("#user").hide()
				$("#userinfo").fadeIn()

auth_cookie()

logged_in = (data) ->
	assertion = null
	
	complete_login = ->
		verbAnnotation {verb: "logging in and beginning a new authenticated session"}
		auth_cookie? data.cookie
		switch_socket()


	if data?.status isnt 'okay'
		verbAnnotation verb: "server rejected login request: #{data?.reason}"
		# console.log data
		
	else if data.cookie
		if data?.exists or auth or me.score() < 100
			unless auth
				me.accelerate_cleanup()

			complete_login()
		else
			bootbox.dialog "<h4>Would you like to transfer your current score to your authenticated account?</h4> <p>This will allow you to play as the same user on multiple computers and allow your score to persist beyond cookie clears. While your score may still be deleted after a period of inactivity in popular rooms, you will be last in line for eviction.<p> <em>Note that if you log out of your current session, you will not be able to play as the current user without logging back in.</em>", [
				{
					label: "Don't Transfer"
					class: 'btn'
					callback: ->
						me.accelerate_cleanup()
						complete_login()
						return true
				}
				{
					label: "Transfer to "+data.email,
					class: "btn-primary"
					callback: ->
						me.transfer_account(data.cookie)
						complete_login()
						return true
				}

			]

		

switch_socket = ->
	return unless sock
	# console.log 'merpity werpity'
	sock.hide_disconnect = true
	sock.disconnect()
	room.users = {}
	sock.connect()
	sock.hide_disconnect = false


show_local_login = ->
	form = """
		<p>Sign in with an email address and password. New email addresses are registered automatically on this self-hosted server.</p>
		<label>Email <input id="auth-email" type="email" autocomplete="email"></label>
		<label>Password <input id="auth-password" type="password" autocomplete="current-password"></label>
	"""
	bootbox.dialog form, [
		{
			label: 'Cancel'
			class: 'btn'
		}
		{
			label: 'Sign In'
			class: 'btn-primary'
			callback: ->
				email = $('#auth-email').val()
				password = $('#auth-password').val()
				if connected() and email and password.length >= 8
					me.link {email, password}
				true
		}
	]

$("a[href='#signin']").click (e) ->
	show_local_login()
	e.preventDefault()

$("a[href='#logout']").click (e) ->
	auth_cookie(null)
	switch_socket()
	e.preventDefault()


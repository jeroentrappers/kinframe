<script lang="ts">
	import { api, authFetch, call, type User } from '$lib/api/client';
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { auth, PLACEHOLDER_NAME, safeNext } from '$lib/auth.svelte';
	import { discovery } from '$lib/discovery.svelte';
	import { frames } from '$lib/frames.svelte';
	import { formatBytes, formatDuration } from '$lib/format';
	import { squareAvatar } from '$lib/media';
	import { push } from '$lib/push.svelte';
	import { problemMessage } from '$lib/problem';
	import { toasts } from '$lib/toast.svelte';
	import { i18n, t } from '$lib/i18n/index.svelte';
	import Avatar from '$components/Avatar.svelte';
	import Dialog from '$components/Dialog.svelte';
	import Icon from '$components/Icon.svelte';
	import LanguagePicker from '$components/LanguagePicker.svelte';
	import TelegramLinkSection from '$components/telegram/TelegramLinkSection.svelte';
	import SocialSettings from '$components/social/SocialSettings.svelte';
	import { PUSH_ACTIONS, type KnownPushAction } from '$lib/pushPayload';
	import ChoiceGroup from '$components/leaving/ChoiceGroup.svelte';
	import OtherServers from '$components/remote/OtherServers.svelte';
	import { crashReportsEnabled, setCrashReportsEnabled } from '$lib/crash';
	import { familyHref, startFlow, view } from '$lib/family.svelte';
	import { feeds } from '$lib/feeds.svelte';
	import { canInviteToFeed, canPostToFeed, isFeedAdmin } from '$lib/feeds';
	import FeedCover from '$components/feed/FeedCover.svelte';

	// Settings (simple-app.md §3.4): from a family profile's gear (?family=<id>) "This family", then "App"; from the
	// family list only "App".
	const fam = $derived(feeds.get(page.url.searchParams.get('family') ?? '') ?? null);
	const familyRows = $derived.by(() => {
		const f = fam;
		if (!f) return [];
		const admin = isFeedAdmin(f.role);
		const rows: { href: string; label: 'family.rowGeneral' | 'family.rowCircles' | 'family.rowBirthdays' | 'family.rowWays' | 'family.rowInvites' | 'family.rowReports' | 'family.rowLeave'; hint?: 'family.rowGeneralHint' | 'family.rowWaysHint' | 'family.rowInvitesHint' | 'family.rowLeaveHint' }[] = [];
		if (admin) rows.push({ href: `/feeds/${f.id}?tab=settings`, label: 'family.rowGeneral', hint: 'family.rowGeneralHint' });
		if (discovery.social) rows.push({ href: `/feeds/${f.id}?tab=circles`, label: 'family.rowCircles' });
		if (discovery.birthdays) rows.push({ href: `/feeds/${f.id}?tab=birthdays`, label: 'family.rowBirthdays' });
		if ((admin && (discovery.photoSources || discovery.emailInbox || discovery.telegram)) || (discovery.googlePhotosImport && canPostToFeed(f.role))) rows.push({ href: `/feeds/${f.id}?tab=sources`, label: 'family.rowWays', hint: 'family.rowWaysHint' });
		if (canInviteToFeed(f as { role: typeof f.role; posters_can_invite?: boolean })) rows.push({ href: `/feeds/${f.id}?tab=invites`, label: 'family.rowInvites', hint: 'family.rowInvitesHint' });
		if (admin && discovery.chats) rows.push({ href: `/feeds/${f.id}?tab=reports`, label: 'family.rowReports' });
		rows.push({ href: `/feeds/${f.id}?tab=members#fyou-title`, label: 'family.rowLeave', hint: 'family.rowLeaveHint' });
		return rows;
	});

	// After a first sign-in without a name claim: ask once, then continue where they were going.
	const welcome = page.url.searchParams.get('welcome') === '1';
	const welcomeNext = safeNext(page.url.searchParams.get('next'));
	let name = $state(auth.me?.display_name === PLACEHOLDER_NAME ? '' : (auth.me?.display_name ?? ''));
	let saving = $state(false);
	let uploading = $state(false);
	let avatarInput: HTMLInputElement | undefined = $state();
	const dirty = $derived(name.trim() !== (auth.me?.display_name ?? '') && name.trim().length > 0);

	async function saveName(e: SubmitEvent) {
		e.preventDefault();
		saving = true;
		try {
			auth.me = await call(api.PATCH('/v1/me', { body: { display_name: name.trim() } }));
			toasts.success(t('settings.nameSaved'));
			if (welcome) await goto(welcomeNext);
		} catch (err) {
			toasts.error(problemMessage(err));
		} finally {
			saving = false;
		}
	}

	async function onAvatar(e: Event & { currentTarget: HTMLInputElement }) {
		const file = e.currentTarget.files?.[0];
		e.currentTarget.value = '';
		if (!file) return;
		uploading = true;
		try {
			const blob = await squareAvatar(file);
			const res = await authFetch('/v1/me/avatar', { method: 'PUT', headers: { 'Content-Type': 'image/jpeg' }, body: blob });
			auth.me = (await res.json()) as User;
			toasts.success(t('settings.avatarSaved'));
		} catch (err) {
			toasts.error(problemMessage(err));
		} finally {
			uploading = false;
		}
	}

	async function removeAvatar() {
		try {
			await call(api.DELETE('/v1/me/avatar'));
			if (auth.me) auth.me = { ...auth.me, avatar_url: null };
		} catch (err) {
			toasts.error(problemMessage(err));
		}
	}

	async function saveLocale(l: string) {
		try {
			auth.me = await call(api.PATCH('/v1/me', { body: { locale: l } }));
			await push.syncLocale();
		} catch {
			/* the UI already switched; the server copy is only for push texts */
		}
	}

	const limits = $derived(discovery.limits);

	// Crash reports (docs/spec/crash-reporting.md §4): this device only. Off stops sending at once, on applies at
	// the next start.
	let crashReports = $state(crashReportsEnabled());
	function toggleCrashReports(e: Event & { currentTarget: HTMLInputElement }) {
		crashReports = e.currentTarget.checked;
		setCrashReportsEnabled(crashReports);
	}

	// A reminder's notification button when no tab was open (README §6.3): the worker opened this page with it.
	$effect(() => {
		const a = page.url.searchParams.get('push_action');
		if (!a || !(PUSH_ACTIONS as readonly string[]).includes(a)) return;
		const url = new URL(page.url);
		url.searchParams.delete('push_action');
		void goto(url, { replaceState: true, noScroll: true, keepFocus: true });
		void push.applyAction(a as KnownPushAction);
	});

	async function togglePush(e: Event & { currentTarget: HTMLInputElement }) {
		const on = e.currentTarget.checked;
		try {
			if (on) {
				const ok = await push.enable();
				if (ok) toasts.success(t('push.enabled'));
				else e.currentTarget.checked = false;
			} else {
				await push.disable();
				toasts.show(t('push.disabled'));
			}
		} catch (err) {
			e.currentTarget.checked = push.subscribed;
			toasts.error(problemMessage(err));
		}
	}

	async function signOut() {
		await push.signOut();
		await auth.signOut();
	}

	// Account deletion (App Store and Play require it in the apps): owners hand over or remove their frames first.
	let deleteOpen = $state(false);
	let deleteItems = $state(false);
	let deleting = $state(false);
	const ownedFrames = $derived(frames.list.filter((f) => f.role === 'owner'));
	const ownedNames = $derived(new Intl.ListFormat(i18n.tag, { type: 'conjunction' }).format(ownedFrames.map((f) => f.name)));

	let deletePhotos = $state<'take' | 'leave'>('take');
	function openDelete() {
		deleteItems = false;
		deletePhotos = 'take';
		deleteOpen = true;
		void frames.load(true);
	}

	async function deleteAccount() {
		deleting = true;
		try {
			// Leaving (README §5.21): `photos` take (default) or leave; older servers get `remove_items`.
			if (discovery.leaving) await call(api.DELETE('/v1/me', { body: { photos: deletePhotos } }));
			else await call(api.DELETE('/v1/me', { params: { query: { remove_items: deleteItems } } }));
		} catch (err) {
			deleting = false;
			toasts.error(problemMessage(err));
			return;
		}
		deleteOpen = false;
		toasts.success(t('account.deleted'));
		await push.forget();
		await auth.signOut();
	}
</script>

<svelte:head><title>{t('settings.title')} · kinframe</title></svelte:head>

<div class="container page narrow">
	{#if fam}<a href="/feeds/{fam.id}" class="back"><Icon name="chevronLeft" size={18} />{fam.name}</a>{:else if feeds.list.length}<a href={familyHref()} class="back"><Icon name="chevronLeft" size={18} />{t('nav.family')}</a>{/if}
	<div class="page-header"><h1>{t('settings.title')}</h1></div>

	<div class="stack">
		{#if fam && !welcome}
			<h2 class="group-h">{t('family.thisFamily')}</h2>
			<section class="card links" aria-label={t('family.thisFamily')}>
				<div class="fam-head">
					<FeedCover name={fam.name} url={fam.cover_url} size={40} />
					<span class="s-label">{fam.name}</span>
				</div>
				{#each familyRows as r (r.label)}
					<a class="row between link-row" href={r.href}>
						<span><span class="s-label">{t(r.label)}</span>{#if r.hint}<span class="hint">{t(r.hint)}</span>{/if}</span>
						<Icon name="chevronRight" size={20} />
					</a>
				{/each}
			</section>
			<h2 class="group-h">{t('family.app')}</h2>
		{/if}
		<section class="card card-pad" aria-labelledby="profile-title">
			<div class="section-title"><h2 id="profile-title">{t('settings.profile')}</h2></div>
			<div class="profile">
				<div class="avatar-col">
					<Avatar name={auth.me?.display_name ?? ''} url={auth.me?.avatar_url} size={88} />
					<input bind:this={avatarInput} type="file" accept="image/jpeg,image/png,image/webp" hidden onchange={onAvatar} />
					<div class="row-wrap">
						<button class="btn btn-sm" onclick={() => avatarInput?.click()} disabled={uploading}>
							{#if uploading}<span class="spinner" aria-hidden="true"></span>{:else}<Icon name="upload" size={16} />{/if}
							{t('settings.changePhoto')}
						</button>
						{#if auth.me?.avatar_url}
							<button class="btn btn-ghost btn-sm" onclick={removeAvatar}>{t('settings.removePhoto')}</button>
						{/if}
					</div>
				</div>
				<form class="stack grow" onsubmit={saveName}>
					{#if welcome}
						<div class="welcome" role="status">
							<strong>{t('settings.welcomeTitle')}</strong>
							<span class="muted">{t('settings.welcomeBody')}</span>
						</div>
					{/if}
					<div class="field">
						<label for="display-name">{t('settings.displayName')}</label>
						<!-- svelte-ignore a11y_autofocus -->
						<input id="display-name" class="input" maxlength="40" required bind:value={name} autocomplete="nickname" autofocus={welcome} />
						<span class="hint">{t('settings.displayNameHint')}</span>
					</div>
					{#if auth.me?.email}
						<div class="field">
							<span class="label">{t('settings.email')}</span>
							<span class="muted">{auth.me.email}</span>
						</div>
					{/if}
					<div><button class="btn btn-primary" type="submit" disabled={!dirty || saving}>{t('common.save')}</button></div>
				</form>
			</div>
		</section>

		<section class="card card-pad" aria-labelledby="pref-title">
			<div class="section-title"><h2 id="pref-title">{t('settings.preferences')}</h2></div>
			<div class="row between">
				<div>
					<p class="label">{t('settings.language')}</p>
					<p class="hint">{t('settings.languageHint')}</p>
				</div>
				<LanguagePicker onchange={saveLocale} />
			</div>
			{#if discovery.sentryDsn}
				<label class="switch crash-switch">
					<input type="checkbox" checked={crashReports} onchange={toggleCrashReports} />
					<span>
						<span class="s-label">{t('settings.crashReports')}</span>
						<span class="hint">{t('settings.crashReportsHint')}</span>
					</span>
				</label>
			{/if}
		</section>

		<section class="card card-pad" aria-labelledby="view-title">
			<div class="section-title"><h2 id="view-title">{t('simple.settingTitle')}</h2></div>
			<label class="switch">
				<input type="checkbox" checked={view.simple} onchange={(e) => view.set(e.currentTarget.checked)} data-testid="simple-view" />
				<span>
					<span class="s-label">{t('simple.simpleView')}</span>
					<span class="hint">{t('simple.settingHint')}</span>
				</span>
			</label>
		</section>

		<a class="card card-pad row between shop-link" href="/history">
			<span><span class="s-label">{t('family.sentHistory')}</span><span class="hint">{t('family.sentHistoryHint')}</span></span>
			<Icon name="chevronRight" size={20} />
		</a>

		<section class="card card-pad" aria-labelledby="push-title">
			<div class="section-title"><h2 id="push-title">{t('push.title')}</h2></div>
			{#if !push.supported}
				<p class="muted small"><Icon name="bellOff" size={16} /> {t('push.unsupported')}</p>
			{:else if !push.available}
				<p class="muted small"><Icon name="bellOff" size={16} /> {t('push.serverOff')}</p>
			{:else}
				<label class="switch">
					<input type="checkbox" checked={push.subscribed} onchange={togglePush} disabled={push.busy || (push.permission === 'denied' && !push.subscribed)} />
					<span>
						<span class="s-label">{t('push.toggle')}</span>
						<span class="hint">{t('push.toggleHint')}</span>
					</span>
				</label>
				{#if push.permission === 'denied'}
					<p class="callout callout-warn small push-note" role="status"><Icon name="alert" size={18} />{t('push.blockedHelp')}</p>
				{/if}
			{/if}
		</section>

		<!-- Family social: reminders, email digest, read receipts, blocked people, milestones -->
		<SocialSettings />

		{#if discovery.telegram}
			<TelegramLinkSection />
		{/if}

		{#if discovery.photoSources || discovery.googlePhotosImport}
			<a class="card card-pad row between shop-link" href="/photo-sources">
				<span>
					<span class="s-label">{t('sources.myTitle')}</span>
					<span class="hint">{t('sources.settingsHint')}</span>
				</span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}

		<!-- Another family, whatever the person is in already (simple-app.md §3.4) -->
		<button type="button" class="card card-pad row between shop-link start-family" onclick={() => startFlow.begin('name')}>
			<span>
				<span class="s-label">{t('start.start')}</span>
				<span class="hint">{t('start.startBody')}</span>
			</span>
			<Icon name="plus" size={20} />
		</button>

		<!-- Leaving and other servers (README §5.21, §5.22) -->
		{#if discovery.leaving}
			<a class="card card-pad row between shop-link" href="/settings/memories">
				<span><span class="s-label">{t('leaving.memoriesTitle')}</span><span class="hint">{t('leaving.memoriesHint')}</span></span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}
		{#if auth.me?.is_operator && discovery.leaving}
			<a class="card card-pad row between shop-link" href="/settings/ownership">
				<span><span class="s-label">{t('leaving.opLink')}</span><span class="hint">{t('leaving.opLinkHint')}</span></span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}
		{#if auth.me?.is_operator && discovery.remoteFamilies}
			<a class="card card-pad row between shop-link" href="/settings/servers">
				<span><span class="s-label">{t('remote.opLink')}</span><span class="hint">{t('remote.opLinkHint')}</span></span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}

		{#if auth.me?.is_operator && (auth.me.remote_help === true || discovery.remoteHelp)}
			<a class="card card-pad row between shop-link" href="/settings/remote-help">
				<span><span class="s-label">{t('remoteHelp.opLink')}</span><span class="hint">{t('remoteHelp.opLinkHint')}</span></span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}

		{#if auth.me?.is_operator && discovery.shop}
			<a class="card card-pad row between shop-link" href="/settings/reservations">
				<span>
					<span class="s-label">{t('reservations.settingsLink')}</span>
					<span class="hint">{t('reservations.settingsHint')}</span>
				</span>
				<Icon name="chevronRight" size={20} />
			</a>
		{/if}

		<section class="card card-pad" aria-labelledby="server-title">
			<div class="section-title"><h2 id="server-title">{t('settings.server')}</h2></div>
			<dl class="facts">
				<div><dt>{t('settings.serverName')}</dt><dd>{discovery.name}</dd></div>
				<div><dt>{t('settings.version')}</dt><dd class="num">{discovery.doc?.version ?? '–'}</dd></div>
				<div><dt>{t('settings.address')}</dt><dd class="mono">{location.host}</dd></div>
				<div><dt>{t('settings.maxItems')}</dt><dd class="num">{limits.max_items_per_send}</dd></div>
				<div><dt>{t('settings.maxVideo')}</dt><dd class="num">{formatDuration(limits.max_video_seconds)}</dd></div>
				<div><dt>{t('settings.maxUpload')}</dt><dd class="num">{formatBytes(limits.max_upload_bytes, i18n.tag)}</dd></div>
			</dl>
			{#if discovery.serverId}<OtherServers />{/if}
			{#if auth.mode === 'dev'}<p class="hint dev-note"><span class="badge">DEV</span> {t('settings.devMode')}</p>{/if}
		</section>

		<section class="card card-pad row between" aria-label={t('settings.signOut')}>
			<p class="muted small">{t('settings.signedInAs', { name: auth.me?.display_name ?? '' })}</p>
			<button class="btn" onclick={signOut}><Icon name="logout" size={18} />{t('settings.signOut')}</button>
		</section>

		<div class="row delete-row">
			<button class="btn btn-danger-ghost btn-sm" onclick={openDelete}><Icon name="trash" size={16} />{t('account.delete')}</button>
		</div>

		<p class="faint tiny about">
			{t('settings.about')}
			<span aria-hidden="true">·</span> <a href="/privacy">{t('legal.privacy')}</a>
			<span aria-hidden="true">·</span> <a href="/terms">{t('legal.terms')}</a>
		</p>
	</div>
</div>

<Dialog bind:open={deleteOpen} title={t('account.deleteTitle')}>
	<div class="stack">
		{#if ownedFrames.length > 0}
			<p>{t('account.deleteOwner', { frames: ownedNames })}</p>
		{:else}
			<p class="muted">{t('account.deleteBody')}</p>
			{#if discovery.leaving}
				<ChoiceGroup
					name="delete-photos"
					legend={t('leaving.deleteLegend')}
					bind:value={deletePhotos}
					options={[
						{ id: 'take', label: t('leaving.deleteTake'), hint: t('leaving.deleteTakeHint') },
						{ id: 'leave', label: t('leaving.deleteLeave'), hint: t('leaving.deleteLeaveHint', { name: auth.me?.display_name ?? '' }) }
					]}
				/>
			{:else}
				<label class="switch"><input type="checkbox" bind:checked={deleteItems} /><span>{t('account.deleteItems')}</span></label>
				{#if !deleteItems}<p class="hint">{t('account.deleteItemsHint')}</p>{/if}
			{/if}
		{/if}
	</div>
	{#snippet footer()}
		<button class="btn btn-ghost" onclick={() => (deleteOpen = false)}>{t('common.cancel')}</button>
		{#if ownedFrames.length === 0}
			<button class="btn btn-danger" onclick={deleteAccount} disabled={deleting}>{t('account.delete')}</button>
		{/if}
	{/snippet}
</Dialog>

<style>
	.back {
		display: inline-flex;
		align-items: center;
		gap: 4px;
		color: var(--text-muted);
		text-decoration: none;
		font-weight: 600;
		margin-bottom: var(--s-4);
	}
	.group-h {
		font-size: 0.8rem;
		text-transform: uppercase;
		letter-spacing: 0.06em;
		color: var(--text-faint);
		font-family: var(--font-body);
		margin: var(--s-2) 0 0;
	}
	.links {
		padding: 0;
		overflow: hidden;
	}
	.fam-head {
		display: flex;
		align-items: center;
		gap: var(--s-3);
		padding: var(--s-3) var(--s-4);
	}
	.link-row {
		padding: var(--s-3) var(--s-4);
		border-top: 1px solid var(--border);
		color: inherit;
		text-decoration: none;
	}
	.link-row:hover {
		background: var(--surface-2);
	}
	.link-row .hint {
		display: block;
	}
	.delete-row {
		justify-content: center;
	}
	.welcome {
		display: grid;
		gap: 4px;
		padding: 14px 16px;
		border-radius: var(--radius, 12px);
		background: var(--accent-soft, color-mix(in srgb, var(--accent) 12%, transparent));
	}
	.narrow {
		max-width: 760px;
	}
	.profile {
		display: flex;
		gap: var(--s-5);
		flex-wrap: wrap;
	}
	.avatar-col {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--s-3);
	}
	.grow {
		flex: 1;
		min-width: 240px;
	}
	.between {
		justify-content: space-between;
		flex-wrap: wrap;
	}
	.facts {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
		gap: var(--s-3);
		margin: 0;
	}
	.facts dt {
		font-size: 0.78rem;
		color: var(--text-faint);
		font-weight: 650;
		text-transform: uppercase;
		letter-spacing: 0.05em;
	}
	.facts dd {
		margin: 2px 0 0;
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.mono {
		font-family: ui-monospace, Menlo, monospace;
		font-size: 0.9rem;
	}
	.switch > span {
		display: flex;
		flex-direction: column;
	}
	.s-label {
		font-weight: 600;
	}
	.crash-switch {
		margin-top: var(--s-4);
	}
	.push-note {
		margin-top: var(--s-3);
	}
	.shop-link {
		color: inherit;
		text-decoration: none;
	}
	.start-family {
		width: 100%;
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.shop-link > span {
		display: flex;
		flex-direction: column;
	}
	.dev-note {
		margin-top: var(--s-3);
	}
	.about {
		text-align: center;
		padding-top: var(--s-3);
	}
</style>

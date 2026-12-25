<script lang="ts">
	import { untrack } from 'svelte';
	import type { Circle, FeedSummary, FrameSummary } from '$lib/api/client';
	import { discovery } from '$lib/discovery.svelte';
	import { viaFamily } from '$lib/family';
	import { shows } from '$lib/family.svelte';
	import { t, tn } from '$lib/i18n/index.svelte';
	import Dialog from '../Dialog.svelte';
	import Icon from '../Icon.svelte';
	import FeedCover from '../feed/FeedCover.svelte';
	import { myCircles } from '../social/AudiencePicker.svelte';

	/**
	 * The composer's "Change" (simple-app.md §3.2): the person's families as checkboxes (one post to several families
	 * is one send to several feeds), per family one of its circles instead of the whole family, and below them the
	 * frames they may send to. A frame that shows a family ticked as *Everyone* gets the post through it: ticked and
	 * greyed, "via {family}", and not sent as a direct recipient.
	 */
	let {
		open = $bindable(false),
		families,
		frames = [],
		chosen,
		chosenFrames = [],
		circleOf,
		onchoose
	}: {
		open?: boolean;
		/** Families the person can post to, home family first. */
		families: FeedSummary[];
		/** Frames the person may send to (`send` permission). */
		frames?: FrameSummary[];
		chosen: string[];
		chosenFrames?: string[];
		circleOf: Record<string, string | null>;
		onchoose: (ids: string[], circleOf: Record<string, string | null>, frameIds: string[]) => void;
	} = $props();

	const uid = $props.id();
	let picked = $state<string[]>([]);
	let pickedFrames = $state<string[]>([]);
	let circlePick = $state<Record<string, string | null>>({});
	let circles = $state<Record<string, Circle[]>>({});

	$effect(() => {
		if (!open) return;
		untrack(() => {
			picked = [...chosen];
			pickedFrames = [...chosenFrames];
			circlePick = { ...circleOf };
			if (discovery.social)
				for (const f of families) void myCircles(f.id).then((c) => (circles = { ...circles, [f.id]: c }));
			for (const fr of frames) void shows.load(fr.id);
		});
	});

	/** Ticked families with the whole family as the audience, in the sheet's order. */
	const everyone = $derived(families.map((f) => f.id).filter((id) => picked.includes(id) && !circlePick[id]));
	const via = $derived(Object.fromEntries(frames.map((fr) => [fr.id, viaFamily(shows.byFrame[fr.id], everyone)])));
	/** Frames sent to directly: ticked and not reached through a ticked family. */
	const directFrames = $derived(frames.map((fr) => fr.id).filter((id) => pickedFrames.includes(id) && !via[id]));

	function toggle(id: string) {
		picked = picked.includes(id) ? picked.filter((x) => x !== id) : [...picked, id];
	}

	function toggleFrame(id: string) {
		pickedFrames = pickedFrames.includes(id) ? pickedFrames.filter((x) => x !== id) : [...pickedFrames, id];
	}

	function done() {
		if (!picked.length && !directFrames.length) return;
		onchoose(
			families.map((f) => f.id).filter((id) => picked.includes(id)),
			circlePick,
			directFrames
		);
		open = false;
	}
</script>

<Dialog bind:open title={t('compose.changeTitle')}>
	<fieldset>
		<legend class="visually-hidden">{t('compose.family')}</legend>
		{#each families as f (f.id)}
			{@const on = picked.includes(f.id)}
			<div class="fam" class:checked={on}>
				<label class="opt">
					<input type="checkbox" checked={on} onchange={() => toggle(f.id)} data-testid="family-option" />
					<FeedCover name={f.name} url={f.cover_url} size={32} />
					<span class="grow">{f.name}<span class="muted tiny"> · {tn('family.frames', f.subscription_count)}</span></span>
				</label>
				{#if on && (circles[f.id]?.length ?? 0) > 0}
					<label class="circle">
						<span class="visually-hidden">{t('social.shareWith', { family: f.name })}</span>
						<select class="select select-sm" value={circlePick[f.id] ?? ''} onchange={(e) => (circlePick = { ...circlePick, [f.id]: e.currentTarget.value || null })} data-testid="audience">
							<option value="">{t('compose.everyone')}</option>
							{#each circles[f.id] ?? [] as c (c.id)}<option value={c.id}>{c.name}</option>{/each}
						</select>
					</label>
				{/if}
			</div>
		{/each}
	</fieldset>
	{#if frames.length}
		<fieldset class="frames" aria-labelledby="{uid}-frames">
			<h3 id="{uid}-frames" class="section">{t('nav.frames')}</h3>
			{#each frames as fr (fr.id)}
				{@const through = via[fr.id] ? families.find((f) => f.id === via[fr.id]) : undefined}
				{@const on = !!through || pickedFrames.includes(fr.id)}
				<label class="fam opt" class:checked={on && !through} class:via={!!through}>
					<input type="checkbox" checked={on} disabled={!!through} onchange={() => toggleFrame(fr.id)} data-testid="frame-option" />
					<span class="frame-icon"><Icon name="frame" size={18} /></span>
					<span class="grow">{fr.name}{#if through}<span class="muted tiny"> · {t('compose.viaFamily', { family: through.name })}</span>{/if}</span>
				</label>
			{/each}
		</fieldset>
	{/if}
	{#snippet footer()}
		<button class="btn btn-ghost" onclick={() => (open = false)}>{t('common.cancel')}</button>
		<button class="btn btn-primary" onclick={done} disabled={!picked.length && !directFrames.length} id="{uid}-done">{t('common.done')}</button>
	{/snippet}
</Dialog>

<style>
	fieldset {
		border: 0;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 6px;
	}
	.fam {
		border: 1.5px solid var(--border);
		border-radius: var(--r);
	}
	.fam.checked {
		border-color: var(--primary);
		background: color-mix(in srgb, var(--primary-soft) 55%, var(--surface));
	}
	.opt {
		display: flex;
		align-items: center;
		gap: var(--s-3);
		padding: 8px 12px;
		cursor: pointer;
	}
	.circle {
		display: block;
		padding: 0 12px 10px 52px;
	}
	.circle select {
		width: 100%;
	}
	.frames {
		margin-top: var(--s-4);
	}
	.section {
		margin: 0 0 2px;
		font-size: 0.95rem;
	}
	.fam.via {
		cursor: default;
		opacity: 0.6;
	}
	.frame-icon {
		display: grid;
		place-items: center;
		width: 32px;
		height: 32px;
		border-radius: var(--r);
		background: var(--surface-2);
		flex: none;
	}
	.grow {
		flex: 1;
		min-width: 0;
	}
</style>

<script>
	import '../app.css';
	import favicon from '$lib/assets/astertune.png';
	
	let { children } = $props();
</script>

<svelte:head>
	<link rel="icon" type="image/png" href={favicon} />
</svelte:head>

<main>
	{@render children?.()}
</main>

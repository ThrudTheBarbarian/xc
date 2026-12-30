// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import uxkitSidebar from './uxkit-sidebar.mjs';
import previousVersions from './versions-sidebar.mjs';

// The site's sidebar. The "Previous versions" group (versions-sidebar.mjs) is
// added at the bottom of Language, mirroring this structure for each release.
const SIDEBAR = [
		{ label: 'Introduction', slug: 'index' },
		{
			label: 'Compiler (xcc)',
			items: [
				{ label: 'Overview', slug: 'compiler' },
				{
					label: 'Architecture',
					items: [
						{ label: 'Overview', slug: 'compiler/architecture' },
						{ label: 'Data-parallel extraction', slug: 'compiler/architecture/extraction' },
						{ label: 'GPU kernels', slug: 'compiler/architecture/gpu-kernels' },
						{ label: 'Tiles, devices and the network', slug: 'compiler/architecture/tiling' },
						{ label: 'Optimisations', slug: 'compiler/architecture/optimisations' },
					],
				},
				{
					label: 'Language',
					collapsed: true,
					items: [
						{ label: 'Overview', slug: 'compiler/language' },
						{ label: 'Parallel blocks (par)', slug: 'compiler/language/par' },
						{ label: 'Lexical structure', slug: 'compiler/language/lexical' },
						{ label: 'Preprocessor', slug: 'compiler/language/preprocessor' },
						{ label: 'Types', slug: 'compiler/language/types' },
						{ label: 'Operators', slug: 'compiler/language/operators' },
						{ label: 'Statements & control flow', slug: 'compiler/language/statements' },
						{ label: 'Functions', slug: 'compiler/language/functions' },
						{ label: 'Classes', slug: 'compiler/language/classes' },
						{ label: 'Inheritance & protocols', slug: 'compiler/language/inheritance' },
						{ label: 'Bound methods & callbacks', slug: 'compiler/language/bound-methods' },
						{ label: 'Blocks', slug: 'compiler/language/blocks' },
						{ label: 'Errors (throws / try / catch)', slug: 'compiler/language/errors' },
						{ label: 'Heap, ARC & weak refs', slug: 'compiler/language/memory' },
						{ label: 'Cryptographic support', slug: 'compiler/language/crypto' },
						{ label: 'Collections & strings', slug: 'compiler/language/collections' },
						{ label: 'Tensors', slug: 'compiler/language/tensors' },
						{ label: 'Threading', slug: 'compiler/language/threading' },
						{ label: 'Modules & shared libraries', slug: 'compiler/language/modules' },
						{ label: 'Inline assembly', slug: 'compiler/language/inline-asm' },
						{ label: 'Grammar', slug: 'compiler/language/grammar' },
					],
				},
				{
					label: 'Standard library',
					collapsed: true,
					items: [
						{ label: 'Overview', slug: 'compiler/api' },
						{
							label: 'Foundation',
							items: [
								{ label: 'Overview', slug: 'compiler/api/foundation' },
								{ label: 'Array', slug: 'compiler/api/array' },
								{ label: 'AttributedString', slug: 'compiler/api/attributedstring' },
								{ label: 'Bag', slug: 'compiler/api/bag' },
								{ label: 'BinaryHeap', slug: 'compiler/api/binaryheap' },
								{ label: 'Cache', slug: 'compiler/api/cache' },
								{ label: 'CharacterSet', slug: 'compiler/api/characterset' },
								{ label: 'Coder', slug: 'compiler/api/coder' },
								{ label: 'CSV', slug: 'compiler/api/csv' },
								{ label: 'Data', slug: 'compiler/api/data' },
								{ label: 'Expression', slug: 'compiler/api/expression' },
								{ label: 'IndexSet', slug: 'compiler/api/indexset' },
								{ label: 'Inference', slug: 'compiler/api/inference' },
								{ label: 'JSON', slug: 'compiler/api/json' },
								{ label: 'Map', slug: 'compiler/api/map' },
								{ label: 'NotificationCenter', slug: 'compiler/api/notificationcenter' },
								{ label: 'Null', slug: 'compiler/api/null' },
								{ label: 'Number', slug: 'compiler/api/number' },
								{ label: 'NumberFormatter', slug: 'compiler/api/numberformatter' },
								{ label: 'Object', slug: 'compiler/api/object' },
								{ label: 'OperationQueue', slug: 'compiler/api/operationqueue' },
								{ label: 'Predicate', slug: 'compiler/api/predicate' },
								{ label: 'Progress', slug: 'compiler/api/progress' },
								{ label: 'Qwen35', slug: 'compiler/api/qwen35' },
								{ label: 'Range', slug: 'compiler/api/range' },
								{ label: 'Regex', slug: 'compiler/api/regex' },
								{ label: 'RunLoop', slug: 'compiler/api/runloop' },
								{ label: 'SearchIndex', slug: 'compiler/api/searchindex' },
								{ label: 'Set', slug: 'compiler/api/set' },
								{ label: 'EventQueue', slug: 'compiler/api/eventqueue' },
								{ label: 'Socket', slug: 'compiler/api/socket' },
								{ label: 'SortDescriptor', slug: 'compiler/api/sortdescriptor' },
								{ label: 'StateMachine', slug: 'compiler/api/statemachine' },
								{ label: 'String', slug: 'compiler/api/string' },
								{ label: 'Tensor', slug: 'compiler/api/tensor' },
								{ label: 'Tokenizer', slug: 'compiler/api/tokenizer' },
								{ label: 'UdpSocket', slug: 'compiler/api/udpsocket' },
								{ label: 'UndoManager', slug: 'compiler/api/undomanager' },
								{ label: 'Validator', slug: 'compiler/api/validator' },
							],
						},
						{
							label: 'Protocols',
							items: [
								{ label: 'Codable', slug: 'compiler/api/codable' },
								{ label: 'Comparable', slug: 'compiler/api/comparable' },
								{ label: 'Copying', slug: 'compiler/api/copying' },
								{ label: 'Enumerable', slug: 'compiler/api/enumerable' },
								{ label: 'Error', slug: 'compiler/api/error' },
								{ label: 'Hashable', slug: 'compiler/api/hashable' },
							],
						},
						{
							label: 'System utilities',
							items: [
								{ label: 'Assert', slug: 'compiler/api/assert' },
								{ label: 'AsyncFiles', slug: 'compiler/api/asyncfiles' },
								{ label: 'Bundle', slug: 'compiler/api/bundle' },
								{ label: 'Directory', slug: 'compiler/api/directory' },
								{ label: 'FILE', slug: 'compiler/api/file' },
								{ label: 'FileHandle', slug: 'compiler/api/filehandle' },
								{ label: 'Files', slug: 'compiler/api/files' },
								{ label: 'Http', slug: 'compiler/api/http' },
								{ label: 'IPC', slug: 'compiler/api/ipc' },
								{ label: 'Log', slug: 'compiler/api/log' },
								{ label: 'Math', slug: 'compiler/api/math' },
								{ label: 'NetworkMonitor', slug: 'compiler/api/networkmonitor' },
								{ label: 'Plugin', slug: 'compiler/api/plugin' },
								{ label: 'Settings', slug: 'compiler/api/settings' },
								{ label: 'Sort', slug: 'compiler/api/sort' },
								{ label: 'Stdio', slug: 'compiler/api/stdio' },
								{ label: 'Url', slug: 'compiler/api/url' },
								{ label: 'XcParser', slug: 'compiler/api/xcparser' },
							],
						},
						{
							label: '6502 (8-bit)',
							items: [
								{ label: 'Overview', slug: 'compiler/api/6502' },
								{ label: 'Bank switching', slug: 'compiler/api/mapdata' },
								{ label: 'Gfx', slug: 'compiler/api/gfx' },
								{ label: 'GfxFactory', slug: 'compiler/api/gfxfactory' },
								{ label: 'Heap', slug: 'compiler/api/heap' },
								{ label: 'Memory', slug: 'compiler/api/memory' },
								{ label: 'Platform symbols', slug: 'compiler/api/symbols' },
								{ label: 'Stdio (xt6502)', slug: 'compiler/api/stdio-xt6502' },
								{ label: 'String (xt6502)', slug: 'compiler/api/string-xt6502' },
								{ label: 'System', slug: 'compiler/api/system' },
								{ label: 'Time', slug: 'compiler/api/time' },
								{ label: 'Vbi', slug: 'compiler/api/vbi' },
							],
						},
					],
				},
				uxkitSidebar,
				{
					label: 'Compiler usage',
					collapsed: true,
					items: [
						{ label: 'Overview', slug: 'compiler/usage' },
						{ label: 'Allocator & ARC', slug: 'compiler/usage/allocator-arc' },
						{ label: 'C programs', slug: 'compiler/usage/c-programs' },
						{ label: 'Catching use of a freed object', slug: 'compiler/usage/check-freed' },
						{ label: 'C++ programs', slug: 'compiler/usage/cpp-programs' },
						{ label: 'CLI flag reference', slug: 'compiler/usage/cli' },
						{ label: 'Debugging', slug: 'compiler/usage/debugging' },
						{ label: 'Environment & settings', slug: 'compiler/usage/environment' },
						{ label: 'Install', slug: 'compiler/usage/install' },
						{ label: 'Linker scripts (.lnk)', slug: 'compiler/usage/linker-scripts' },
						{ label: 'Memory models', slug: 'compiler/usage/memory-models' },
						{ label: 'Optimisation', slug: 'compiler/usage/optimization' },
					],
				},
				{
					label: 'Benchmarks',
					collapsed: true,
					items: [
						{ label: 'Overview', slug: 'compiler/benchmarks' },
						{ label: 'Performance: CPU', slug: 'compiler/performance' },
						{ label: 'Performance: GPU', slug: 'compiler/benchmarks/gpu' },
						{ label: 'Performance: C', slug: 'compiler/benchmarks/c' },
						{ label: 'Performance: C++', slug: 'compiler/benchmarks/cpp' },
						{ label: 'Performance: networked', slug: 'compiler/benchmarks/network' },
						{ label: 'Sources', slug: 'compiler/benchmark-sources' },
						{ label: 'How to DIY', slug: 'compiler/benchmarks/how-to-diy' },
						{ label: 'Build the visualiser', slug: 'compiler/benchmarks/build-the-visualiser' },
					],
				},
				{ label: 'Future work', slug: 'compiler/future-work' },
				{
					label: 'Downloads',
					collapsed: true,
					items: [
						{ label: 'Most Recent Release', slug: 'compiler/downloads' },
						{ label: 'Historical Releases', slug: 'compiler/downloads/historical' },
						{ label: 'ChangeLog', slug: 'compiler/downloads/changelog' },
					],
				},
			],
		},
		{
			label: 'Rocks (interface editor)',
			collapsed: true,
			items: [
				{ label: 'Rocks', slug: 'rocks' },
			],
		},
		{
			label: 'Tutorials',
			collapsed: true,
			items: [
				{ label: 'One program, six platforms (Make)', slug: 'tutorials/cross-build-make' },
				{ label: 'One program, six platforms (Windows)', slug: 'tutorials/cross-build-windows' },
				{ label: 'Hello UX: a window on every platform', slug: 'tutorials/hello-ux' },
				{ label: 'A GPU Mandelbrot you can zoom', slug: 'tutorials/mandelbrot' },
				{ label: 'A GPU on another machine', slug: 'tutorials/remote-gpu' },
				{ label: 'An xc function in a Python program', slug: 'tutorials/python' },
				{ label: 'A music player in Rocks', slug: 'rocks/tutorial' },
			],
		},
		{ label: 'Report a bug', slug: 'feedback' },
		{ label: 'Contributing', slug: 'contributing' },
		{ label: 'Contributor licence', slug: 'contributor-licence' },
	];

function withVersions(sidebar) {
	const prev = previousVersions(sidebar);
	if (!prev) return sidebar;
	const copy = structuredClone(sidebar);
	const find = (items) => {
		for (const it of items) {
			if (it.label === 'Language' && it.items) return it;
			if (it.items) {
				const f = find(it.items);
				if (f) return f;
			}
		}
		return null;
	};
	find(copy).items.push(prev);
	return copy;
}

// https://astro.build/config
export default defineConfig({
	site: 'https://compile-xc.org',
	integrations: [
		starlight({
			title: 'xc',
			description:
				'xc, a heterogeneous data-parallel language, and xcc, its compiler: ordinary loops in xc or C run across every CPU core and on GPUs through Metal, CUDA, Vulkan and WebGPU, on several GPUs at once or over the network, with no GPU toolkit.',
			customCss: ['./src/styles/xtc.css'],
			// The grammar pages' `bnf` blocks: Shiki has no grammar language,
			// so plain text, without a warning for every copy of the page.
			expressiveCode: { shiki: { langAlias: { bnf: 'txt' } } },
			// Each page's sidebar trimmed to its own tree (versions-sidebar.mjs).
			routeMiddleware: './src/routeData.ts',
			// Browser-tab icon, cropped to the golden jigsaw piece (see public/).
			favicon: '/favicon.png',
			head: [
				{
					tag: 'link',
					attrs: { rel: 'apple-touch-icon', sizes: '180x180', href: '/apple-touch-icon.png' },
				},
			],
			// The header's link to the repository (Starlight 0.38 requires
			// `social` to be present in any case).
			social: [{ icon: 'github', label: 'xc on GitHub', href: 'https://github.com/ThrudTheBarbarian/xc' }],
			sidebar: withVersions(SIDEBAR),
		}),
	],
});

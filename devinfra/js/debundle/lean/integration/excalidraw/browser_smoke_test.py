"""Check the pinned Excalidraw editor and native browser module behavior."""

# gazelle:include_dep //testing/frontend_visual:fixtures

import asyncio
import json
import os
import subprocess
from pathlib import Path, PurePosixPath
from typing import NotRequired, TypedDict

import httpx
import pytest
import pytest_bazel
from playwright.async_api import ConsoleMessage, Error, Playwright, Request as BrowserRequest, Response, expect
from python.runfiles import Runfiles
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import FileResponse
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

from devinfra.testing.undeclared_outputs import undeclared_outputs_dir
from testing.asgi import serve_app_in_loop
from testing.frontend_visual.context import deterministic_browser_context

pytest_plugins = ("testing.frontend_visual.fixtures",)
pytestmark = pytest.mark.asyncio(loop_scope="session")

SCROLL = "packages/excalidraw/scene/scroll.mjs"
FILE_SYSTEM_FAMILIES = ("file-open-", "directory-open-", "file-save-")


class ResolvedMove(TypedDict):
    chunk: str
    owner: str
    units: list[int]
    source: str
    target: str
    members: dict[str, dict[str, str]]


class Placement(TypedDict):
    moves: list[ResolvedMove]
    renames: dict[tuple[str, str], str]


class RandomDraw(TypedDict):
    bits: str
    radix36: str


class ArraySortObservation(TypedDict):
    property: str
    keys: list[list[int]]
    order: list[int]


class StartupInputs(TypedDict):
    random: list[RandomDraw]
    now: list[int]


class BrowserDeployment(StartupInputs):
    clipboard: dict[str, bool]
    workerType: str
    platform: str
    userAgent: str
    arraySorts: list[ArraySortObservation]


class CoreJSRun(TypedDict):
    end: str
    module: NotRequired[str]
    ordinal: NotRequired[int]
    reason: NotRequired[str]
    evaluated: dict[str, list[int]]
    declarations: dict[str, dict[str, list[str]]]
    output: list[str]
    registrations: list[dict[str, str]]
    calls: list[str]
    removals: list[dict[str, str]]
    listenerArguments: list[dict[str, str | bool]]
    reactRoot: dict[str, bool]
    canvas2d: list[int]
    imageSources: list[str | None]
    imports: list[str]
    randomConsumed: int
    nowConsumed: int
    queuedMicrotasks: int
    messageChannels: dict[str, int]


def resolve(runfiles: Runfiles, path: str) -> Path:
    resolved = runfiles.Rlocation(path)
    assert resolved is not None, path
    return Path(resolved)


def bundled_file(runfiles: Runfiles, env_var: str, name: str) -> Path:
    (path,) = (path for path in os.environ[env_var].split() if path.endswith(f"/{name}"))
    return resolve(runfiles, path)


@pytest.fixture(scope="session")
def editor_source(runfiles: Runfiles) -> Path:
    bundle = bundled_file(runfiles, "EXCALIDRAW_OUTPUTS", "bundle")
    roster = bundled_file(runfiles, "EXCALIDRAW_INPUTS", "js-files.txt")
    (name,) = (line.split("\t")[1] for line in roster.read_text().splitlines() if line.startswith("editor.js\t"))
    return bundle / name


def serve_file(url: str, file: Path, *, headers: dict[str, str] | None = None) -> Route:
    assert file.is_file(), file

    async def get(_: Request) -> FileResponse:
        return FileResponse(file, headers=headers)

    return Route(f"/{url}", get)


def install_editor_overlay(
    app: Starlette, source: Path, files: dict[str, Path], *, replacements: set[str] | None = None
) -> None:
    replacements = replacements or {source.name}
    for name in files:
        if name not in replacements and (source.parent / name).exists(follow_symlinks=False):
            raise ValueError(f"the emitted route shadows an original public asset ({name})")
    app.router.routes[:0] = [serve_file(name, path) for name, path in files.items()]


def replay_app(bundle: Path, index: Path, fonts: Path) -> Starlette:
    return Starlette(
        routes=[
            serve_file("", index, headers={"Permissions-Policy": "unload=(self)"}),
            Mount("/fonts", app=StaticFiles(directory=fonts)),
            Mount("/", app=StaticFiles(directory=bundle, follow_symlink=True)),
        ]
    )


@pytest.fixture
def editor_app(runfiles: Runfiles, editor_source: Path) -> Starlette:
    return replay_app(
        editor_source.parent,
        bundled_file(runfiles, "EXCALIDRAW_INPUTS", "chunks") / "index.html",
        resolve(runfiles, os.environ["EXCALIDRAW_PACKAGE"]) / "dist/prod/fonts",
    )


@pytest.fixture(scope="session")
def editor_providers(runfiles: Runfiles, editor_source: Path) -> list[str]:
    metafile = bundled_file(runfiles, "EXCALIDRAW_OUTPUTS", "bundle_metadata.json")
    outputs = json.loads(metafile.read_text())["outputs"]
    (output,) = (path for path in outputs if PurePosixPath(path).name == editor_source.name)
    bundle = PurePosixPath(output).parent
    return [
        PurePosixPath(dependency["path"]).relative_to(bundle).as_posix()
        for dependency in outputs[output]["imports"]
        if dependency["kind"] == "import-statement" and not dependency.get("external")
    ]


async def smoke(
    playwright_driver: Playwright,
    origin: str,
    source: Path,
    providers: list[str],
    *,
    served_files: dict[str, Path] | None = None,
    trace_startup: bool = False,
    replay_startup_inputs: StartupInputs | None = None,
) -> dict[str, object]:
    editor = source.name
    async with deterministic_browser_context(
        playwright_driver, viewport={"width": 1280, "height": 800}, frozen_now_ms=None
    ) as context:
        page = await context.new_page()
        if trace_startup:
            await page.add_init_script(
                r"""(replay => {
                if (globalThis !== globalThis.top) return;
                const registrations = globalThis.__debundleStartupRegistrations = [];
                const removals = globalThis.__debundleStartupRemovals = [];
                const apply = Reflect.apply;
                const api = navigator.clipboard;
                globalThis.__debundleStartupFeatures = {
                    platform: navigator.platform,
                    userAgent: navigator.userAgent,
                    workerType: typeof Worker,
                    clipboard: {
                        available: 'clipboard' in navigator,
                        readText: !!api && 'readText' in api,
                        writeText: !!api && 'writeText' in api,
                        write: !!api && 'write' in api,
                        item: 'ClipboardItem' in window,
                        toBlob: 'toBlob' in HTMLCanvasElement.prototype,
                    },
                };
                const randomDescriptor = Object.getOwnPropertyDescriptor(Math, 'random');
                const nowDescriptor = Object.getOwnPropertyDescriptor(Date, 'now');
                const sortDescriptor = Object.getOwnPropertyDescriptor(Array.prototype, 'sort');
                const randomBytes = new DataView(new ArrayBuffer(8));
                const randomValues = [];
                const nowValues = [];
                const arraySorts = [];
                const numberToString = Number.prototype.toString;
                const functionSource = Function.prototype.toString;
                const decodeRandom = bits => {
                    randomBytes.setBigUint64(0, BigInt('0x' + bits));
                    return randomBytes.getFloat64(0);
                };
                const replayRandom = replay?.random.map(draw => decodeRandom(draw.bits));
                let randomOverran = false;
                let nowOverran = false;
                let recording = true;
                const scheduler = [];
                const calls = [];
                const recordScheduler = event => {
                    calls.push(Array.isArray(event) ? event[1] : event);
                    scheduler.push(event);
                };
                const ports = new WeakMap();
                const startedPorts = new Set();
                const restore = [];
                // Observe the native operations without probing ports or running a queued callback early.
                const wrap = (owner, key, member, handler) => {
                    const descriptor = Object.getOwnPropertyDescriptor(owner, key);
                    const proxy = new Proxy(descriptor[member], handler);
                    Object.defineProperty(owner, key, {...descriptor, [member]: proxy});
                    restore.push(() => {
                        // Cached method references must resume native dispatch too.
                        delete handler.apply;
                        delete handler.construct;
                        const current = Object.getOwnPropertyDescriptor(owner, key);
                        if (current?.[member] === proxy) {
                            Object.defineProperty(owner, key, {...current, [member]: descriptor[member]});
                        }
                    });
                    return proxy;
                };
                const canvases = [];
                const contexts = [];
                const images = [];
                const getAttribute = Element.prototype.getAttribute;
                wrap(Document.prototype, 'createElement', 'value', {apply(target, receiver, args) {
                    const element = apply(target, receiver, args);
                    if (receiver === document) {
                        if (element instanceof HTMLCanvasElement) canvases.push(element);
                        if (element instanceof HTMLImageElement) images.push(element);
                    }
                    return element;
                }});
                wrap(HTMLCanvasElement.prototype, 'getContext', 'value', {apply(target, canvas, args) {
                    const result = apply(target, canvas, args);
                    calls.push('getContext');
                    contexts.push({canvas: canvases.indexOf(canvas), kind: args[0],
                        filter: result !== null && 'filter' in result});
                    return result;
                }});
                wrap(globalThis, 'MessageChannel', 'value', {construct(target, args, newTarget) {
                    const channel = Reflect.construct(target, args, newTarget);
                    recordScheduler('MessageChannel');
                    return channel;
                }});
                for (const key of ['port1', 'port2']) {
                    wrap(MessageChannel.prototype, key, 'get', {apply(target, receiver, args) {
                        const port = Reflect.apply(target, receiver, args);
                        ports.set(port, key);
                        recordScheduler(key);
                        return port;
                    }});
                }
                wrap(MessagePort.prototype, 'onmessage', 'set', {apply(target, port, args) {
                    const result = Reflect.apply(target, port, args);
                    startedPorts.add(port);
                    recordScheduler([ports.get(port), 'onmessage', typeof args[0]]);
                    return result;
                }});
                wrap(MessagePort.prototype, 'postMessage', 'value', {apply(target, port, args) {
                    const result = Reflect.apply(target, port, args);
                    recordScheduler([ports.get(port), 'postMessage']);
                    return result;
                }});
                wrap(globalThis, 'queueMicrotask', 'value', {apply(target, receiver, args) {
                    if (typeof args[0] === 'function') {
                        args[0] = new Proxy(args[0], {apply(callback, thisArg, values) {
                            if (recording) recordScheduler('deliverMicrotask');
                            return Reflect.apply(callback, thisArg, values);
                        }});
                    }
                    const result = Reflect.apply(target, receiver, args);
                    recordScheduler('queueMicrotask');
                    return result;
                }});
                // Record only the pinned comparator that projects one own data key
                // from both objects. The browser still receives the original comparator.
                const stringKeyCompare = /^\s*\(\s*(?<left>[\w$]+)\s*,\s*(?<right>[\w$]+)\s*\)\s*=>\s*\k<left>\s*\.\s*(?<key>[\w$]+)\s*>\s*\k<right>\s*\.\s*\k<key>\s*\?\s*1\s*:\s*-\s*1\s*$/;
                const ownData = (owner, key) => Object.getOwnPropertyDescriptor(owner, key)?.value;
                const observedSort = wrap(Array.prototype, 'sort', 'value', {apply(target, array, args) {
                    const comparator = args[0];
                    const property = recording && Array.isArray(array) && typeof comparator === 'function'
                        ? stringKeyCompare.exec(apply(functionSource, comparator, []))?.groups.key : undefined;
                    if (property === undefined) return apply(target, array, args);
                    const size = ownData(array, 'length');
                    const identifiers = new Map();
                    const keys = [];
                    for (let index = 0; index < size; index++) {
                        const item = ownData(array, index);
                        if (item === null || typeof item !== 'object') return apply(target, array, args);
                        const key = ownData(item, property);
                        if (typeof key !== 'string') return apply(target, array, args);
                        identifiers.set(item, index);
                        keys.push(Array.from({length: key.length}, (_, i) => key.charCodeAt(i)));
                    }
                    const result = apply(target, array, args);
                    const order = Array.from({length: size}, (_, index) => identifiers.get(ownData(result, index)));
                    arraySorts.push({property, keys, order});
                    return result;
                }});
                const sameDescriptor = (actual, expected) => actual &&
                    actual.value === expected.value && actual.get === expected.get && actual.set === expected.set &&
                    actual.writable === expected.writable && actual.enumerable === expected.enumerable &&
                    actual.configurable === expected.configurable;
                const observedRandom = wrap(Math, 'random', 'value', {apply(target, receiver, args) {
                    if (!recording) return apply(target, receiver, args);
                    const sample = randomValues.length;
                    if (replayRandom && sample >= replayRandom.length) {
                        randomOverran = true;
                        throw new Error('Math.random exhausted the startup input');
                    }
                    const value = replayRandom ? replayRandom[sample] : apply(target, receiver, args);
                    randomBytes.setFloat64(0, value);
                    calls.push('Math.random');
                    randomValues.push({
                        bits: randomBytes.getBigUint64(0).toString(16).padStart(16, '0'),
                        radix36: apply(numberToString, value, [36]),
                    });
                    return value;
                }});
                const observedNow = wrap(Date, 'now', 'value', {apply(target, receiver, args) {
                    if (!recording) return apply(target, receiver, args);
                    const sample = nowValues.length;
                    if (replay && sample >= replay.now.length) {
                        nowOverran = true;
                        throw new Error('Date.now exhausted the startup input');
                    }
                    const value = replay ? replay.now[sample] : apply(target, receiver, args);
                    if (!Number.isSafeInteger(value)) throw new Error('Date.now returned a non-integer startup input');
                    calls.push('Date.now');
                    nowValues.push(value);
                    return value;
                }});
                const observedRandomDescriptor = {...randomDescriptor, value: observedRandom};
                const observedNowDescriptor = {...nowDescriptor, value: observedNow};
                const observedSortDescriptor = {...sortDescriptor, value: observedSort};
                const listenerDescriptors = ['addEventListener', 'removeEventListener'].map(method =>
                    [method, Object.getOwnPropertyDescriptor(EventTarget.prototype, method)]);
                globalThis.__finishDebundleStartup = () => {
                    recording = false;
                    globalThis.__debundleStartupScheduler = scheduler.slice();
                    globalThis.__debundleStartedPorts = startedPorts.size;
                    globalThis.__debundleStartupCalls = calls.slice();
                    const randomWasIntact = sameDescriptor(
                        Object.getOwnPropertyDescriptor(Math, 'random'), observedRandomDescriptor
                    );
                    const nowWasIntact = sameDescriptor(
                        Object.getOwnPropertyDescriptor(Date, 'now'), observedNowDescriptor
                    );
                    const sortWasIntact = sameDescriptor(
                        Object.getOwnPropertyDescriptor(Array.prototype, 'sort'), observedSortDescriptor
                    );
                    for (const undo of restore) undo();
                    for (const [method, original] of listenerDescriptors) {
                        if (!sameDescriptor(Object.getOwnPropertyDescriptor(EventTarget.prototype, method), original)) {
                            throw new Error(`EventTarget.prototype.${method} descriptor was not restored`);
                        }
                    }
                    Object.defineProperty(Math, 'random', randomDescriptor);
                    Object.defineProperty(Date, 'now', nowDescriptor);
                    if (!sameDescriptor(Object.getOwnPropertyDescriptor(Math, 'random'), randomDescriptor)) {
                        throw new Error('Math.random descriptor was not restored');
                    }
                    if (!sameDescriptor(Object.getOwnPropertyDescriptor(Date, 'now'), nowDescriptor)) {
                        throw new Error('Date.now descriptor was not restored');
                    }
                    if (!sameDescriptor(Object.getOwnPropertyDescriptor(Array.prototype, 'sort'), sortDescriptor)) {
                        throw new Error('Array.prototype.sort descriptor was not restored');
                    }
                    if (!randomWasIntact) throw new Error('The startup graph replaced Math.random');
                    if (!nowWasIntact) throw new Error('The startup graph replaced Date.now');
                    if (!sortWasIntact) throw new Error('The startup graph replaced Array.prototype.sort');
                    if (randomOverran || (replayRandom && randomValues.length !== replayRandom.length)) {
                        throw new Error('Math.random did not consume the exact startup input');
                    }
                    if (nowOverran || (replay && nowValues.length !== replay.now.length)) {
                        throw new Error('Date.now did not consume the exact startup input');
                    }
                    globalThis.__debundleStartupContexts = contexts;
                    globalThis.__debundleStartupImageSources = images.map(image => apply(getAttribute, image, ['src']));
                    globalThis.__debundleStartupInputs = {random: randomValues, now: nowValues};
                    globalThis.__debundleStartupArraySorts = arraySorts;
                    const root = document.getElementById('root');
                    // React DOM derives these two property names from its first two random draws.
                    if (randomValues.length < 2) throw new Error('Missing random inputs for the React root markers');
                    const suffix = index => randomValues[index].radix36.slice(2);
                    const containerKey = '__reactContainer$' + suffix(0);
                    const listeningKey = '_reactListening' + suffix(1);
                    const marker = (owner, prefix, expected) => {
                        const keys = Object.getOwnPropertyNames(owner).filter(key => key.startsWith(prefix));
                        if (keys.length !== 1 || keys[0] !== expected) return undefined;
                        const d = Object.getOwnPropertyDescriptor(owner, expected);
                        return d?.enumerable && d.configurable && d.writable ? d.value : undefined;
                    };
                    const container = marker(root, '__reactContainer$', containerKey);
                    globalThis.__debundleStartupRoot = {
                        childElements: root.childElementCount,
                        containerObject: container !== null && typeof container === 'object',
                        rootListening: marker(root, '_reactListening', listeningKey) === true,
                        documentListening: marker(document, '_reactListening', listeningKey) === true,
                    };
                };
                const observe = (method, rows) => {
                    wrap(EventTarget.prototype, method, 'value', {apply(native, receiver, args) {
                        const [type, listener, options] = args;
                        const root = document.getElementById('root');
                        const target = receiver === window ? 'window' : receiver === document ? 'document' :
                            receiver === root ? 'root' : receiver instanceof Element ? 'other-element' : 'other-target';
                        // Do not inspect an options object: native listeners may use
                        // accessors or proxies, and reading them here would add effects.
                        const option = args.length < 3 ? 'omitted' : options === undefined ? 'undefined' :
                            options === null ? 'null' : typeof options === 'boolean' ? options : typeof options;
                        const row = {target, type: typeof type === 'string' ? type : '<non-string>',
                            listenerKind: typeof listener, option};
                        // Position each removal among the registrations without duplicating the trace.
                        if (rows === removals) row.registrationsBefore = registrations.length;
                        calls.push(method);
                        rows.push(row);
                        return apply(native, receiver, args);
                    }});
                };
                observe('addEventListener', registrations);
                observe('removeEventListener', removals);
            })("""
                + json.dumps(replay_startup_inputs)
                + ");"
            )
        errors: list[str] = []
        responses: dict[str, Response] = {}
        requested_files: list[str] = []

        def on_console(message: ConsoleMessage) -> None:
            if message.type == "error":
                errors.append(message.text)

        def on_page_error(error: Error) -> None:
            errors.append(str(error))

        def on_response(response: Response) -> None:
            responses[response.url] = response

        def on_request(request: BrowserRequest) -> None:
            if request.url.startswith(f"{origin}/"):
                requested_files.append(request.url.removeprefix(f"{origin}/"))

        def on_request_failed(request: BrowserRequest) -> None:
            errors.append(f"{request.url}: {request.failure}")

        page.on("console", on_console)
        page.on("pageerror", on_page_error)
        if trace_startup:
            page.on("request", on_request)
        page.on("response", on_response)
        page.on("requestfailed", on_request_failed)
        await page.goto(origin)
        assert await page.evaluate("location.origin") == origin
        await expect(page.locator(".App-toolbar")).to_be_visible()
        startup = await page.evaluate(
            """async () => ({
                calls: globalThis.__debundleStartupCalls ?? null,
                contexts: globalThis.__debundleStartupContexts ?? null,
                imageSources: globalThis.__debundleStartupImageSources ?? null,
                inputs: globalThis.__debundleStartupInputs ?? null,
                features: globalThis.__debundleStartupFeatures ?? null,
                startedPorts: globalThis.__debundleStartedPorts ?? null,
                scheduler: globalThis.__debundleStartupScheduler ?? null,
                reactRootAtReturn: globalThis.__debundleStartupRoot ?? null,
                registrations: globalThis.__debundleStartupRegistrations ?? null,
                removals: globalThis.__debundleStartupRemovals ?? null,
                arraySorts: globalThis.__debundleStartupArraySorts ?? null,
                mainExports: Object.keys(await import('/main.js')).sort(),
                rootChildren: document.querySelector('#root').childElementCount,
                toolbarControls: [...document.querySelectorAll('.App-toolbar [data-testid]')]
                    .map(node => [node.getAttribute('data-testid'), !!node.disabled]).sort(),
                interactiveCanvasCount: document.querySelectorAll('canvas.excalidraw__canvas.interactive').length,
            })"""
        )

        imported_files: dict[str, Path] = {}
        file_system_requests: list[str] = []
        if trace_startup:
            await page.wait_for_load_state("networkidle")
            # The pinned bundle ships two implementations per operation. Capture the
            # selected routes before the first interaction, in operation order.
            for prefix in FILE_SYSTEM_FAMILIES:
                candidates = list(source.parent.glob(f"{prefix}*.js"))
                assert len(candidates) == 2, (prefix, candidates)
                fetched = [file for file in candidates if f"{origin}/{file.name}" in responses]
                assert len(fetched) == 1, (prefix, fetched)
                (selected,) = fetched
                imported_files[selected.name] = selected
            startup["fileSystemFetches"] = list(imported_files)
            file_system_requests = [name for name in requested_files if name in imported_files]
            assert sorted(file_system_requests) == sorted(imported_files)

        # Exercise the editor through its normal entry, then call its scroll export.
        rectangle = page.get_by_test_id("toolbar-rectangle")
        await page.locator("label", has=rectangle).click()
        canvas = page.locator("canvas.excalidraw__canvas.interactive")
        box = await canvas.bounding_box()
        assert box is not None
        await canvas.hover(position={"x": 400, "y": 300})
        await page.mouse.down()
        await page.mouse.move(box["x"] + 600, box["y"] + 450, steps=5)
        await page.mouse.up()
        await expect(page.get_by_test_id("button-undo")).to_be_enabled()

        namespace = await page.evaluate(
            """async (path) => {
                const mod = await import(path);
                return { names: Object.keys(mod).sort(), scroll: mod.Bg({
                    scenePoint: { x: 30, y: 10 },
                    viewportDimensions: { width: 800, height: 600 },
                    zoom: { value: 2 },
                }) };
            }""",
            f"/{editor}",
        )
        assert len(namespace["names"]) == 611
        assert namespace["scroll"] == {"scrollX": 170, "scrollY": 140}
        await page.wait_for_load_state("networkidle")
        assert errors == []
        assert [url for url, response in responses.items() if response.status >= 400] == []
        required_files = {name: source.parent / name for name in ["main.js", editor, *providers]}
        expected_files = required_files | imported_files | (served_files or {})
        for name in required_files:
            assert f"{origin}/{name}" in responses, name
        for name, file in expected_files.items():
            if f"{origin}/{name}" not in responses:
                continue
            assert await responses[f"{origin}/{name}"].body() == file.read_bytes(), name
        probe = await page.evaluate(
            """async entry => {
                const editor = await import(entry);
                const rect = {id: "box", type:"rectangle", x:0, y:0, width:100, height:80, angle:0, locked:false};
                const map = new Map([[rect.id, rect]]), zoom = {value:1}, device = {viewport:{isMobile:false}, isTouchScreen:false};
                const handles = editor.Gj(rect, zoom, map, "mouse", {});
                const [x,y,w,h] = handles.nw;
                const at = (state) => editor.Ij([rect], {selectedElementIds:state}, x+w/2,y+h/2,zoom,"mouse",map,device);
                const hit = at({box:true});
                const fromCoords = (sx,sy) => editor.Jj([0,0,100,80],sx,sy,zoom,"mouse",device);
                const same = Object.values(editor);
                return [same.includes(editor.Fj), same.includes(editor.Gj), same.includes(editor.Hj), w,h,
                    hit?.transformHandleType,hit?.element === rect,at({}) === null,fromCoords(x+w/2,y+h/2),
                    fromCoords(50,40),fromCoords(104,40),editor.Ij([rect],{selectedElementIds:{box:true}},104,40,zoom,"mouse",map,device)?.transformHandleType,editor.Hj([rect],{editingLinearElement:false})];
            }""",
            f"/{editor}",
        )
        assert probe == [True, True, True, 8, 8, "nw", True, True, "nw", False, "e", "e", True]
        return {
            "startup": startup,
            "namespace": namespace,
            "probe": probe,
            "fetched": sorted(responses),
            "fileSystemNetworkOrder": file_system_requests,
        }


async def test_original_editor_replacement_routes(tmp_path: Path) -> None:
    source = tmp_path / "original" / "chunk-HASH.js"
    source.parent.mkdir()
    source.write_text("export const original = true;")
    (source.parent / "provider.js").write_text("export const provider = true;")
    index = tmp_path / "index.html"
    index.write_text("<!doctype html>")
    fonts = tmp_path / "fonts"
    fonts.mkdir()
    certified = tmp_path / "certified"
    (certified / SCROLL).parent.mkdir(parents=True)
    (certified / SCROLL).write_text("export const scroll = true;")
    (certified / source.name).write_text("export const replacement = true;")
    (certified / "provider.js").write_text("export const provider = false;")

    overlay = {name: certified / name for name in (source.name, SCROLL)}
    app = replay_app(source.parent, index, fonts)
    async with serve_app_in_loop(app) as origin, httpx.AsyncClient(base_url=origin, trust_env=False) as client:
        assert (await client.get(f"/{source.name}")).content == source.read_bytes()
        assert (await client.get(f"/{SCROLL}")).status_code == 404
        install_editor_overlay(app, source, overlay)
        for name, file in {
            source.name: certified / source.name,
            SCROLL: certified / SCROLL,
            "provider.js": source.parent / "provider.js",
        }.items():
            response = await client.get(f"/{name}")
            assert str(response.url) == f"{origin}/{name}"
            assert response.status_code == 200
            assert response.content == file.read_bytes()

    existing = source.parent / SCROLL
    existing.parent.mkdir(parents=True)
    existing.write_text("export const original = true;")
    with pytest.raises(ValueError, match="shadows an original public asset"):
        install_editor_overlay(app, source, overlay)


async def test_original_editor(
    playwright_driver: Playwright, editor_app: Starlette, editor_source: Path, editor_providers: list[str]
) -> None:
    async with serve_app_in_loop(editor_app) as origin:
        await smoke(playwright_driver, origin, editor_source, editor_providers)


def run_placements(
    editor_source: Path, runfiles: Runfiles, output: Path, command: list[str | Path], *, lower_all: bool
) -> tuple[dict[str, Path], Placement, object]:
    bundle = editor_source.parent
    config = bundled_file(runfiles, "EXCALIDRAW_INPUTS", "config.yaml")
    spec = bundled_file(runfiles, "EXCALIDRAW_SPEC_FILES", "spec/config_template.yaml").parent
    result = subprocess.run(
        [
            *command,
            "--keep-going",
            *(["--lower-all"] if lower_all else []),
            "--host-promise",
            "standard-globals",
            "--host-promise",
            "import-meta-absent-env",
            "--spec-config",
            config,
            "--modules-root",
            spec / "modules",
            "--chunk",
            "main=main.js",
            "--chunk",
            f"editor={editor_source.name}",
            bundle / "main.js",
            output,
        ],
        capture_output=True,
        text=True,
        timeout=180,
        check=False,
    )
    (undeclared_outputs_dir() / f"{output.name}-placement-verdict.json").write_text(result.stdout)
    assert result.returncode in (0, 2), result.stderr + result.stdout[-4000:]
    verdict = json.loads(result.stdout)
    assert (result.returncode, verdict["status"]) in {(0, "accepted"), (2, "partial")}
    moves: list[ResolvedMove] = verdict["moves"]
    actual = {(move["chunk"], move["owner"]): set(move["units"]) for move in moves}
    assert len(actual) == len(moves), "duplicate accepted owner"
    fixture = resolve(runfiles, os.environ["EXCALIDRAW_ACCEPTED_PLACEMENTS"])
    for row in json.loads(fixture.read_text()):
        owner = (row["chunk"], row["owner"])
        missing = set(row["units"]) - actual.get(owner, set())
        assert not missing, f"CLI skipped previously accepted {owner}: {sorted(missing)}"

    emitted = {file.relative_to(output).as_posix(): file for file in output.rglob("*") if file.is_file()}
    renames = {(row["module"], row["binding"]): row["to"] for row in verdict["renames"]}
    return emitted, Placement(moves=moves, renames=renames), verdict.get("certificateStartup")


def materialized_operations(editor_source: Path, runfiles: Runfiles) -> tuple[dict[str, Path], Placement]:
    """Load the Bazel-built Operations report and complete emitted tree."""
    output = resolve(runfiles, os.environ["EXCALIDRAW_OPERATIONS_TREE"])
    report = resolve(runfiles, os.environ["EXCALIDRAW_OPERATIONS_REPORT"])
    verdict = json.loads(report.read_text())
    (undeclared_outputs_dir() / "default-placement-verdict.json").write_text(report.read_text())
    moves: list[ResolvedMove] = verdict["moves"]
    actual = {(move["chunk"], move["owner"]): set(move["units"]) for move in moves}
    assert len(actual) == len(moves), "duplicate accepted owner in the materialized report"
    fixture = resolve(runfiles, os.environ["EXCALIDRAW_ACCEPTED_PLACEMENTS"])
    for row in json.loads(fixture.read_text()):
        owner = (row["chunk"], row["owner"])
        missing = set(row["units"]) - actual.get(owner, set())
        assert not missing, f"materialized report skipped previously accepted {owner}: {sorted(missing)}"

    emitted = {file.relative_to(output).as_posix(): file for file in output.rglob("*") if file.is_file()}
    assert {"main.js", editor_source.name} <= emitted.keys()
    assert emitted[editor_source.name].read_bytes() != editor_source.read_bytes()
    renames = {(row["module"], row["binding"]): row["to"] for row in verdict["renames"]}
    return emitted, Placement(moves=moves, renames=renames)


def build_operations_split(
    editor_source: Path, runfiles: Runfiles, tmp_path: Path, runner: Path, origin: str, deployment: Path
) -> tuple[dict[str, Path], Placement, object]:
    """Check the materialized tree against the runtime-specific full proof."""
    materialized, materialized_placement = materialized_operations(editor_source, runfiles)
    full, full_placement, certificate = run_placements(
        editor_source, runfiles, tmp_path / "full", [runner, "--check-authored", origin, deployment], lower_all=True
    )
    assert materialized_placement == full_placement, "runtime deployment changed the materialized placement"
    assert materialized.keys() == full.keys()
    for name, published in materialized.items():
        assert published.read_bytes() == full[name].read_bytes(), f"runtime deployment changed emitted {name}"
    bundle = editor_source.parent
    assert {"main.js", editor_source.name} <= materialized.keys()
    assert materialized[editor_source.name].read_bytes() != editor_source.read_bytes()
    # The CLI publishes a complete graph; unchanged original providers can stay
    # on the original static routes. Every changed route is served from its output.
    overlay = {
        name: file
        for name, file in materialized.items()
        if file.suffix in {".js", ".mjs"}
        and (not (bundle / name).exists() or file.read_bytes() != (bundle / name).read_bytes())
    }
    assert {"main.js", editor_source.name} <= overlay.keys()
    for name in overlay:
        if name not in {"main.js", editor_source.name}:
            assert not (bundle / name).exists(), name
    return overlay, materialized_placement, certificate


def save_startup_observations(original: object, split: object) -> None:
    output = undeclared_outputs_dir() / "startup-observations.json"
    output.write_text(json.dumps({"original": original, "split": split}, indent=2) + "\n")


def run_corejs_startup(
    runner: Path, entry: Path, origin: str, deployment: Path, label: str
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [runner, entry, origin, deployment], capture_output=True, text=True, timeout=90, check=False
    )
    outputs = undeclared_outputs_dir()
    (outputs / f"corejs-{label}.json").write_text(result.stdout)
    if result.stderr:
        (outputs / f"corejs-{label}.stderr").write_text(result.stderr)
    return result


def check_corejs_startup(
    result: subprocess.CompletedProcess[str],
    startup: object,
    label: str,
    *,
    certificate: dict[str, object] | None = None,
) -> CoreJSRun:
    assert result.returncode == 0, f"{label} CoreJS runner failed. See corejs-{label}.stderr."
    model: CoreJSRun = json.loads(result.stdout)
    if certificate is not None:
        trace = certificate.copy()
        candidate_certified_normal = trace.pop("candidateCertifiedNormal", None)
        assert trace == model, "the fully lowered CLI traced a different baseline"
        assert candidate_certified_normal is (True if model["end"] == "normal" else None)
    assert model["end"] == "normal", (
        f"{label} CoreJS ended with {model['end']} at {model.get('module')}#{model.get('ordinal')}. "
        f"{model.get('reason', '')} See corejs-{label}.json."
    )
    assert isinstance(startup, dict)
    registrations = startup["registrations"]
    assert isinstance(registrations, list)
    assert registrations
    assert model["calls"] == startup["calls"]
    assert model["registrations"] == [{"target": row["target"], "type": row["type"]} for row in registrations]
    assert model["removals"] == [{"target": row["target"], "type": row["type"]} for row in startup["removals"]]
    assert model["listenerArguments"] == [
        {"listenerKind": row["listenerKind"], "option": row["option"]} for row in registrations
    ]
    assert startup["contexts"] == [{"canvas": index, "kind": "2d", "filter": True} for index in model["canvas2d"]]
    assert model["reactRoot"] == dict.fromkeys(("containerObject", "rootListening", "documentListening"), True)
    assert startup["reactRootAtReturn"] == {"childElements": 0, **model["reactRoot"]}
    assert startup["scheduler"].count("queueMicrotask") == model["queuedMicrotasks"]
    assert model["imageSources"] == startup["imageSources"]
    assert model["nowConsumed"] == len(startup["inputs"]["now"])
    assert model["randomConsumed"] == len(startup["inputs"]["random"])
    assert model["messageChannels"] == {
        "created": startup["scheduler"].count("MessageChannel"),
        "startedPorts": startup["startedPorts"],
    }
    return model


def install_startup_wrapper(app: Starlette, runfiles: Runfiles, tmp_path: Path) -> None:
    """Stop the recorder immediately after main's static import graph evaluates."""
    index = bundled_file(runfiles, "EXCALIDRAW_INPUTS", "chunks") / "index.html"
    html = index.read_text()
    original_script = '<script type="module" src="./main.js"></script>'
    assert html.count(original_script) == 1
    # A classic script observes the realm before the editor's module graph evaluates.
    error_realm_check = """<script>(() => {
        const fail = (owner, detail) => {
            throw new TypeError(`CoreJS Error realm before editor initialization: ${owner}: ${detail}`);
        };
        const method = Symbol(), getter = Symbol();
        const ownProperties = (owner, object, rows) => {
            const keys = Reflect.ownKeys(object);
            for (const [i, [key, value, writable, enumerable, configurable]] of rows.entries()) {
                const property = `${owner}.${String(key)}`;
                if (keys[i] !== key) {
                    fail(property, `expected own key at index ${i}, found ${String(keys[i])}`);
                }
                const descriptor = Object.getOwnPropertyDescriptor(object, key);
                if (!descriptor) fail(property, "missing descriptor");
                if (descriptor.enumerable !== enumerable) fail(property, `expected enumerable=${enumerable}`);
                if (descriptor.configurable !== configurable) fail(property, `expected configurable=${configurable}`);
                if (value === getter) {
                    if (typeof descriptor.get !== "function" || descriptor.set !== undefined) {
                        fail(property, "expected a getter without a setter");
                    }
                } else {
                    if (value === method ? typeof descriptor.value !== "function" : descriptor.value !== value) {
                        fail(property, "unexpected descriptor value");
                    }
                    if (descriptor.writable !== writable) fail(property, `expected writable=${writable}`);
                }
            }
            if (keys.length > rows.length) fail(owner, `unexpected own key ${String(keys[rows.length])}`);
        };
        const prototype = (owner, object, expected, name) => {
            if (Object.getPrototypeOf(object) !== expected) fail(owner, `expected prototype ${name}`);
        };
        const constructorRows = (name, length, prototype) => [
            ["length", length, false, false, true], ["name", name, false, false, true],
            ["prototype", prototype, false, false, false],
        ];
        const domExceptionCodes = ["INDEX_SIZE_ERR", "DOMSTRING_SIZE_ERR", "HIERARCHY_REQUEST_ERR",
            "WRONG_DOCUMENT_ERR", "INVALID_CHARACTER_ERR", "NO_DATA_ALLOWED_ERR", "NO_MODIFICATION_ALLOWED_ERR",
            "NOT_FOUND_ERR", "NOT_SUPPORTED_ERR", "INUSE_ATTRIBUTE_ERR", "INVALID_STATE_ERR", "SYNTAX_ERR",
            "INVALID_MODIFICATION_ERR", "NAMESPACE_ERR", "INVALID_ACCESS_ERR", "VALIDATION_ERR", "TYPE_MISMATCH_ERR",
            "SECURITY_ERR", "NETWORK_ERR", "ABORT_ERR", "URL_MISMATCH_ERR", "QUOTA_EXCEEDED_ERR", "TIMEOUT_ERR",
            "INVALID_NODE_TYPE_ERR", "DATA_CLONE_ERR"].map((name, i) => [name, i + 1, false, true, false]);

        if (typeof Error !== "function") fail("Error", "expected a constructor function");
        if (typeof DOMException !== "function") fail("DOMException", "expected a constructor function");
        if (window.Error !== Error) fail("window.Error", "expected the global Error constructor");
        if (window.DOMException !== DOMException) fail("window.DOMException", "expected the global DOMException constructor");
        const errorProto = Object.getOwnPropertyDescriptor(Error, "prototype")?.value;
        const domProto = Object.getOwnPropertyDescriptor(DOMException, "prototype")?.value;
        if (!errorProto || typeof errorProto !== "object") fail("Error.prototype", "expected a prototype object");
        if (!domProto || typeof domProto !== "object") fail("DOMException.prototype", "expected a prototype object");

        prototype("Error", Error, Function.prototype, "Function.prototype");
        prototype("Error.prototype", errorProto, Object.prototype, "Object.prototype");
        prototype("DOMException", DOMException, Function.prototype, "Function.prototype");
        prototype("DOMException.prototype", domProto, errorProto, "Error.prototype");
        ownProperties("Error", Error, [...constructorRows("Error", 1, errorProto),
            ["captureStackTrace", method, true, false, true], ["isError", method, true, false, true],
            ["stackTraceLimit", 10, true, true, true]]);
        ownProperties("Error.prototype", errorProto, [["constructor", Error, true, false, true],
            ["name", "Error", true, false, true], ["message", "", true, false, true],
            ["toString", method, true, false, true]]);
        ownProperties("DOMException", DOMException, [...constructorRows("DOMException", 0, domProto),
            ...domExceptionCodes]);
        ownProperties("DOMException.prototype", domProto, [
            ...["code", "name", "message"].map(key => [key, getter, false, true, true]),
            ...domExceptionCodes, ["constructor", DOMException, true, false, true],
            [Symbol.toStringTag, "DOMException", false, false, true]]);
    })()</script>"""
    deployment_check = """<script>(() => {
        const root = document.getElementById("root");
        if (document.querySelectorAll("#root").length !== 1 || root.childNodes.length !== 0
            || root.ownerDocument !== document || root.nodeType !== 1
            || typeof document.createElement !== "function" || document.createElement !== Document.prototype.createElement
            || globalThis !== self || self !== window || window.top !== window || window.EXCALIDRAW_ASSET_PATH !== "/"
            || window.EXCALIDRAW_EXPORT_SOURCE !== undefined
            || [typeof require, typeof DO_NOT_EXPORT_CRC, typeof Buffer, typeof define, typeof exports,
                typeof module, typeof global].some(t => t !== "undefined")
            || "netscape" in window || !("ResizeObserver" in window) || !("showOpenFilePicker" in window)
            || window.devicePixelRatio !== 1
            || Set.prototype.constructor !== Set || typeof Object.getOwnPropertyDescriptor(Set.prototype, "add").value !== "function"
            || new Set(["a", "a"]).size !== 1
            || Array.prototype.constructor !== Array || Array[Symbol.species] !== Array
            || Array.prototype !== Object.getPrototypeOf([])
            || typeof Object.getOwnPropertyDescriptor(Array.prototype, "at")?.value !== "function"
            || Element !== window.Element || typeof Element !== "function"
            || typeof Object.getOwnPropertyDescriptor(Element.prototype, "replaceChildren")?.value !== "function"
            || typeof Object.assign !== "function" || Object.getPrototypeOf(Object.assign) !== Function.prototype
            || Object.hasOwn(Object.assign, "apply") || typeof Function.prototype.apply !== "function"
            || typeof __REACT_DEVTOOLS_GLOBAL_HOOK__ !== "undefined"
            || typeof setImmediate !== "undefined" || typeof MessageChannel !== "function"
            || typeof setTimeout !== "function" || typeof clearTimeout !== "function"
            || !["AbortController", "requestAnimationFrame", "Promise", "Map", "Set", "WeakMap", "WeakSet"].every(key =>
                typeof Object.getOwnPropertyDescriptor(window, key)?.value === "function")
            || window.event !== undefined
            || typeof performance !== "object" || typeof performance.now !== "function"
            || typeof Object.getOwnPropertyDescriptor(RegExp.prototype, Symbol.replace)?.value !== "function"
            || Object.getOwnPropertyDescriptor(String.prototype, Symbol.split) !== undefined
            || new Uint8Array(new Uint32Array([1]).buffer)[0] !== 1) {
            throw new Error("CoreJS deployment assumptions differ before editor initialization");
        }
    })()</script>"""
    wrapper = tmp_path / "index.html"
    wrapper.write_text(
        html.replace(
            original_script,
            error_realm_check
            + deployment_check
            + '<script type="module">import "./main.js"; globalThis.__finishDebundleStartup();</script>',
        )
    )
    app.router.routes[0] = serve_file("", wrapper, headers={"Permissions-Policy": "unload=(self)"})


async def test_operations_split_editor(
    playwright_driver: Playwright,
    editor_app: Starlette,
    editor_source: Path,
    editor_providers: list[str],
    runfiles: Runfiles,
    tmp_path: Path,
) -> None:
    """Compare the actual 25-owner CLI output with the original on one origin."""
    runner = resolve(runfiles, os.environ["EDITOR_INIT_RUNNER"])
    install_startup_wrapper(editor_app, runfiles, tmp_path)

    async with serve_app_in_loop(editor_app) as origin:
        original = await smoke(playwright_driver, origin, editor_source, editor_providers, trace_startup=True)
        original_startup = original["startup"]
        assert isinstance(original_startup, dict)
        # In the pinned entry, the two event-option probes surround scheduler setup.
        # React registers the remaining listeners before it queues the first microtask.
        assert original_startup["calls"] == [
            "Date.now",
            "addEventListener",
            "removeEventListener",
            "getContext",
            "MessageChannel",
            "port2",
            "port1",
            "onmessage",
            "Math.random",
            "addEventListener",
            "removeEventListener",
            "Math.random",
            *(["addEventListener"] * (len(original_startup["registrations"]) - 2)),
            "queueMicrotask",
        ]
        assert original_startup["scheduler"] == [
            "MessageChannel",
            "port2",
            "port1",
            ["port1", "onmessage", "function"],
            "queueMicrotask",
        ]
        assert original_startup["contexts"] == [{"canvas": 0, "kind": "2d", "filter": True}]
        sources = original_startup["imageSources"]
        assert len(sources) == 4
        assert all(isinstance(src, str) and src.startswith("data:image/svg+xml,") for src in sources)
        assert len(set(sources)) == len(sources)
        assert original_startup["startedPorts"] == 1
        assert original_startup["removals"] == [
            {"target": "window", "type": "test", "listenerKind": "object", "option": "object", "registrationsBefore": n}
            for n in (1, 2)
        ]
        assert original_startup["rootChildren"] > 0
        features = original_startup["features"]
        deployment: BrowserDeployment = {
            "random": original_startup["inputs"]["random"],
            "now": original_startup["inputs"]["now"],
            "clipboard": features["clipboard"],
            "platform": features["platform"],
            "userAgent": features["userAgent"],
            "workerType": features["workerType"],
            "arraySorts": original_startup["arraySorts"],
        }
        # React DOM samples once for its internal property keys and once for the root listener marker.
        assert len(deployment["random"]) == 2
        assert deployment["now"], "the pinned input did not call Date.now during startup"
        assert deployment["userAgent"]
        assert deployment["workerType"] == "function"
        assert deployment["clipboard"]["available"]
        label_sorts = [row for row in deployment["arraySorts"] if row["property"] == "label" and len(row["keys"]) == 26]
        assert label_sorts, "missing Chromium's 26-label selector sort"
        for row in label_sorts:
            assert sorted(row["order"]) == list(range(26))
            assert all(type(unit) is int and 0 <= unit <= 0xFFFF for key in row["keys"] for unit in key)
        inputs = undeclared_outputs_dir() / "deployment.json"
        inputs.write_text(json.dumps(deployment, indent=2) + "\n")
        overlay, placement, certificate = await asyncio.to_thread(
            build_operations_split, editor_source, runfiles, tmp_path, runner, origin, inputs
        )
        install_editor_overlay(editor_app, editor_source, overlay, replacements={"main.js", editor_source.name})
        split = await smoke(
            playwright_driver,
            origin,
            editor_source,
            editor_providers,
            served_files=overlay,
            trace_startup=True,
            replay_startup_inputs=original_startup["inputs"],
        )
    assert split["namespace"] == original["namespace"]
    assert split["probe"] == original["probe"]
    save_startup_observations(original["startup"], split["startup"])
    (undeclared_outputs_dir() / "file-system-network-order.json").write_text(
        json.dumps({"original": original["fileSystemNetworkOrder"], "split": split["fileSystemNetworkOrder"]}, indent=2)
        + "\n"
    )
    assert split["startup"] == original["startup"]
    # This comparison is evidence about the emitted files, not only a CLI verdict.
    fetched = split["fetched"]
    assert isinstance(fetched, list)
    assert any(f"{origin}/{name}" in fetched for name in overlay if name.endswith(".mjs"))

    original_run = run_corejs_startup(runner, editor_source.parent / "main.js", origin, inputs, "original")
    emitted_run = run_corejs_startup(runner, overlay["main.js"], origin, inputs, "emitted")
    assert isinstance(certificate, dict), "missing the fully lowered CLI's certificate startup"
    source_model = check_corejs_startup(original_run, original_startup, "original", certificate=certificate)
    emitted_model = check_corejs_startup(emitted_run, split["startup"], "emitted")
    assert source_model["output"] == emitted_model["output"]
    assert source_model["imports"] == emitted_model["imports"]
    selected = [name for name in source_model["imports"] if name.startswith(FILE_SYSTEM_FAMILIES)]
    # The model observes import() calls; Playwright observes later network dispatch.
    # Each pinned file-system route is imported once, so route multiplicity is comparable.
    assert sorted(selected) == sorted(original_startup["fileSystemFetches"])
    for move in placement["moves"]:
        source, target = move["source"], move["target"]
        missing = set(move["units"]) - set(source_model["evaluated"].get(source, []))
        assert not missing, f"{move['owner']} did not execute {source} ordinals {sorted(missing)}"
        # Publication keeps the moved units in source order. Imports can shift their target ordinals.
        target_units = emitted_model["evaluated"][target]
        for source_unit, target_unit in zip(sorted(move["units"]), sorted(target_units), strict=True):
            names = source_model["declarations"][source][str(source_unit)]
            assert move["members"].get(str(source_unit), {}).keys() <= set(names)
            # A refused readable rename (e.g. Zustand's duplicate createStore) keeps its source spelling.
            expected_names = [placement["renames"].get((target, name), name) for name in names]
            assert emitted_model["declarations"][target][str(target_unit)] == expected_names, (target, source_unit)


async def test_pinned_dom_style_helper(
    playwright_driver: Playwright, editor_app: Starlette, editor_source: Path, runfiles: Runfiles, tmp_path: Path
) -> None:
    """Run React's unchanged pinned style probe in CoreJS and native Chromium."""
    main = (editor_source.parent / "main.js").read_text()
    begin_marker = "function bs(e,t)"
    end_marker = 'RL=Ps("transitionend")'
    assert main.count(begin_marker) == 1
    begin = main.index(begin_marker)
    end = main.index(end_marker, begin) + len(end_marker)
    helper = main[begin:end]
    event_type = 'IL+"|"+NL+"|"+LL+"|"+aV+"|"+nV+"|"+iV+"|"+RL'
    entry = tmp_path / "pinned-style-probe.mjs"
    entry.write_text(f"var Vr=true;{helper};window.addEventListener({event_type},()=>{{}});")
    runner = resolve(runfiles, os.environ["EDITOR_INIT_RUNNER"])
    process = await asyncio.create_subprocess_exec(
        str(runner), str(entry), stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE
    )
    stdout, stderr = await process.communicate()
    assert process.returncode == 0, stderr.decode()
    modeled = json.loads(stdout)
    async with (
        serve_app_in_loop(editor_app) as origin,
        deterministic_browser_context(
            playwright_driver, viewport={"width": 1280, "height": 800}, frozen_now_ms=None
        ) as context,
    ):
        await context.add_init_script(f"var Vr=true;{helper};window.__pinnedStyleProbe={event_type};")
        page = await context.new_page()
        await page.goto(origin)
        actual = await page.evaluate("window.__pinnedStyleProbe")
    assert modeled["end"] == "normal", modeled.get("reason", modeled)
    assert modeled["registrations"] == [{"target": "window", "type": actual}]
    assert actual == (
        "animationend|animationiteration|animationstart|transitionrun|transitionstart|transitioncancel|transitionend"
    )


async def test_pinned_react_root_expandos(
    playwright_driver: Playwright, editor_app: Starlette, runfiles: Runfiles, tmp_path: Path
) -> None:
    install_startup_wrapper(editor_app, runfiles, tmp_path)
    wrapper = tmp_path / "index.html"
    html = wrapper.read_text()
    entry = '<script type="module">import "./main.js"; globalThis.__finishDebundleStartup();</script>'
    assert html.count(entry) == 1
    before = """<script>(() => {
        const ids = new WeakMap();
        let next = 1;
        const describe = (target) => Object.fromEntries(Reflect.ownKeys(target)
            .filter(key => typeof key === "string")
            .map(key => {
                const d = Object.getOwnPropertyDescriptor(target, key);
                const kind = Object.hasOwn(d, "value") ? "data" : "accessor";
                const v = d.value;
                const type = kind === "data" ? typeof v : null;
                let id = null;
                if (v !== null && (type === "object" || type === "function")) {
                    if (!ids.has(v)) ids.set(v, next++);
                    id = ids.get(v);
                }
                return [key, {kind, enumerable: d.enumerable, configurable: d.configurable,
                    writable: kind === "data" ? d.writable : null, valueType: type,
                    value: type === "string" || type === "number" || type === "boolean" ? v : null,
                    valueId: id}];
            }));
        window.__expandoSnapshot = () => ({root: describe(document.getElementById("root")),
            document: describe(document)});
        window.__expandoBefore = window.__expandoSnapshot();
    })()</script>"""
    after = '<script type="module">import "./main.js"; globalThis.__expandoProbe = {before: window.__expandoBefore, after: window.__expandoSnapshot()};</script>'
    wrapper.write_text(html.replace(entry, before + after))
    async with (
        serve_app_in_loop(editor_app) as origin,
        deterministic_browser_context(
            playwright_driver, viewport={"width": 1280, "height": 800}, frozen_now_ms=None
        ) as context,
    ):
        page = await context.new_page()
        await page.goto(origin)
        observed = await page.evaluate("window.__expandoProbe")
    assert observed is not None
    before_root = observed["before"]["root"]
    after_root = observed["after"]["root"]
    before_document = observed["before"]["document"]
    after_document = observed["after"]["document"]
    assert before_root == {}
    added_root = set(after_root) - set(before_root)
    added_document = set(after_document) - set(before_document)
    (container_key,) = (key for key in added_root if key.startswith("__reactContainer$"))
    (listening_key,) = (key for key in added_root if key.startswith("_reactListening"))
    assert added_root == {container_key, listening_key}
    assert added_document == {listening_key}
    assert after_root[container_key] == {
        "kind": "data",
        "enumerable": True,
        "configurable": True,
        "writable": True,
        "valueType": "object",
        "value": None,
        "valueId": after_root[container_key]["valueId"],
    }
    assert isinstance(after_root[container_key]["valueId"], int)
    listening = {
        "kind": "data",
        "enumerable": True,
        "configurable": True,
        "writable": True,
        "valueType": "boolean",
        "value": True,
        "valueId": None,
    }
    assert after_root[listening_key] == listening
    assert after_document[listening_key] == listening
    (undeclared_outputs_dir() / "expando-before-after.json").write_text(json.dumps(observed, indent=2))


@pytest.fixture
def react_startup_overlay(
    editor_app: Starlette, editor_source: Path, runfiles: Runfiles, tmp_path: Path
) -> tuple[Starlette, str, Path, Path]:
    """Copy only the pinned React and ReactDOM client modules into an entry."""
    source = editor_source.read_text()
    main = (editor_source.parent / "main.js").read_text()
    helper = editor_source.parent / "chunk-BLPUKQJE.js"
    assert source.count("var po=") == source.count("var mo=") == source.count("var oU=") == 1
    assert main.count("var V_=") == main.count("var Q9=") == main.count("});var ig=") == 1
    assert main.count('RegExp("^[:A-Z_a-z') == 1
    regexp_start = main.index('RegExp("^[:A-Z_a-z')
    regexp = main[regexp_start : main.index("),v7={}", regexp_start) + 1]
    regexp_probe = tmp_path / "react-regexp.mjs"
    regexp_probe.write_text(
        "const regexp = " + regexp + '; window.addEventListener(regexp.source + ":" + regexp.flags, () => {});\n'
    )
    react = tmp_path / "react.mjs"
    react.write_text(
        'import{b as Ve}from"./chunk-BLPUKQJE.mjs";'
        + source[source.index("var po=") : source.index("var oU=")]
        + "export{mo as R};\n"
    )
    startup = tmp_path / "react-startup.mjs"
    startup.write_text(
        'import{R}from"./react.mjs";import{b as kn,c as T}from"./chunk-BLPUKQJE.mjs";'
        + main[main.index("var V_=") : main.index("});var ig=", main.index("var Q9=")) + 3]
        + '\nvar kS=T(R()),W9=T(Q9());var root=globalThis.document.getElementById("root");'
        + 'W9.createRoot(root).render(kS.createElement("div",{id:"probe"},"hello"));'
    )
    (tmp_path / "chunk-BLPUKQJE.mjs").write_text(helper.read_text())
    index = bundled_file(runfiles, "EXCALIDRAW_INPUTS", "chunks") / "index.html"
    html = index.read_text()
    entry = '<script type="module" src="./main.js"></script>'
    assert html.count(entry) == 1
    wrapper = tmp_path / "react-startup.html"
    wrapper.write_text(
        html.replace(
            entry,
            """<script type="module">
            import "./react-startup.mjs";
            const root = document.getElementById("root");
            const input = structuredClone(globalThis.__reactProbeInput);
            const containerKey = "__reactContainer$" + input.random[0].radix36.slice(2);
            const listeningKey = "_reactListening" + input.random[1].radix36.slice(2);
            globalThis.__reactProbe = {root: {
                containerObject: Object.hasOwn(root, containerKey) && typeof root[containerKey] === "object" && root[containerKey] !== null,
                rootListening: Object.hasOwn(root, listeningKey) && root[listeningKey] === true,
                documentListening: Object.hasOwn(document, listeningKey) && document[listeningKey] === true,
            }, queuedMicrotasks: globalThis.__reactProbeQueued(), rendered: root.innerHTML, input};
            </script>""",
        )
    )
    for file in [react, startup, tmp_path / "chunk-BLPUKQJE.mjs"]:
        editor_app.router.routes.insert(0, serve_file(file.name, file))
    editor_app.router.routes.insert(0, serve_file("", wrapper))
    return editor_app, regexp, regexp_probe, startup


async def test_pinned_react_startup_isolated(
    playwright_driver: Playwright, react_startup_overlay: tuple[Starlette, str, Path, Path], runfiles: Runfiles
) -> None:
    """Compare synchronous startup of the pinned React client with Chromium."""
    app, regexp, regexp_probe, startup = react_startup_overlay
    async with (
        serve_app_in_loop(app) as origin,
        deterministic_browser_context(
            playwright_driver, viewport={"width": 1280, "height": 800}, frozen_now_ms=None
        ) as context,
    ):
        page = await context.new_page()
        errors: list[str] = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        await page.add_init_script("""(() => {
            const random = [];
            const native = Math.random;
            const bytes = new DataView(new ArrayBuffer(8));
            Math.random = function() {
                const value = Reflect.apply(native, this, arguments);
                bytes.setFloat64(0, value);
                random.push({bits: bytes.getBigUint64(0).toString(16).padStart(16, '0'),
                    radix36: value.toString(36)});
                return value;
            };
            const host = Object.fromEntries(['Promise', 'AbortController', 'WeakSet', 'requestAnimationFrame', 'event',
                'CompositionEvent', 'TextEvent'].map(key => {
                const descriptor = Object.getOwnPropertyDescriptor(window, key);
                return [key, {present: key in window,
                    ownKind: !descriptor ? 'absent' : 'value' in descriptor ? 'data' : 'accessor',
                    dataType: descriptor && 'value' in descriptor ? typeof descriptor.value : null}];
            }));
            const now = [];
            const nativeNow = Date.now;
            Date.now = function() { const value = Reflect.apply(nativeNow, this, arguments); now.push(value); return value; };
            const queue = Object.getOwnPropertyDescriptor(globalThis, 'queueMicrotask');
            let queued = 0;
            Object.defineProperty(globalThis, 'queueMicrotask', {...queue, value: function(callback) {
                const result = Reflect.apply(queue.value, this, arguments);
                queued++;
                return result;
            }});
            globalThis.__reactProbeQueued = () => queued;
            globalThis.__reactProbeInput = {random, now, host, documentMode: 'documentMode' in document,
                documentModeType: typeof document.documentMode,
                documentOnInput: 'oninput' in document,
                hookType: typeof __REACT_DEVTOOLS_GLOBAL_HOOK__,
                platform: navigator.platform, userAgent: navigator.userAgent};
        })()""")
        await page.goto(origin)
        await expect(page.locator("#probe")).to_have_text("hello")
        observed = await page.evaluate("({input: window.__reactProbe.input, sync: window.__reactProbe})")
        native_regexp = await page.evaluate(
            """expression => {
                const regexp = eval(expression);
                const samples = ['', 'div', '1div', ':svg', '-foo', 'a-b', 'a:b', 'a.b',
                    'a b', 'é', '💯', 'a\\n', 'a\\nb', 'a\\r\\n', 'a-', 'a\\u00B7'];
                return {source: regexp.source, flags: regexp.flags,
                    samples: samples.map(value => [value, regexp.test(value)])};
            }""",
            regexp,
        )
    await asyncio.to_thread(
        (undeclared_outputs_dir() / "react-startup-regexp.json").write_text, json.dumps(native_regexp, indent=2)
    )
    await asyncio.to_thread(
        (undeclared_outputs_dir() / "react-startup-host.json").write_text, json.dumps(observed["input"], indent=2)
    )
    assert not errors, errors
    assert observed["input"]["hookType"] == "undefined"
    assert observed["input"]["host"] == {
        key: {"present": True, "ownKind": "data", "dataType": "function"}
        for key in ("Promise", "AbortController", "WeakSet", "requestAnimationFrame")
    } | {
        "event": {"present": True, "ownKind": "accessor", "dataType": None},
        "CompositionEvent": {"present": True, "ownKind": "data", "dataType": "function"},
        "TextEvent": {"present": True, "ownKind": "data", "dataType": "function"},
    }
    assert observed["input"]["documentMode"] is False
    assert observed["input"]["documentModeType"] == "undefined"
    assert observed["input"]["documentOnInput"] is True
    assert len(observed["input"]["random"]) == 2
    assert observed["sync"]["rendered"] == ""
    assert observed["sync"]["root"] == dict.fromkeys(("containerObject", "rootListening", "documentListening"), True)
    assert observed["sync"]["queuedMicrotasks"] == 1
    assert native_regexp["flags"] == ""
    assert [result for _, result in native_regexp["samples"]] == [
        False,
        True,
        False,
        True,
        False,
        True,
        True,
        True,
        False,
        True,
        False,
        False,
        False,
        False,
        True,
        True,
    ]
    runner = resolve(runfiles, os.environ["EDITOR_INIT_RUNNER"])
    modeled = json.loads(
        await asyncio.to_thread(lambda: subprocess.check_output([runner, regexp_probe, origin], text=True, timeout=90))
    )
    assert modeled["end"] == "normal", modeled
    assert modeled["registrations"] == [
        {"target": "window", "type": native_regexp["source"] + ":" + native_regexp["flags"]}
    ]
    await asyncio.to_thread(
        (undeclared_outputs_dir() / "react-startup-native.json").write_text, json.dumps(observed, indent=2)
    )
    deployment = undeclared_outputs_dir() / "react-startup-host.json"
    result = await asyncio.to_thread(run_corejs_startup, runner, startup, origin, deployment, "react")
    assert result.returncode == 0, result.stderr
    model = json.loads(result.stdout)
    assert model["end"] == "normal", (model.get("module"), model.get("ordinal"), model.get("reason"))
    assert model["reactRoot"] == observed["sync"]["root"]
    assert model["queuedMicrotasks"] == observed["sync"]["queuedMicrotasks"]


async def test_bare_import(playwright_driver: Playwright, editor_app: Starlette, tmp_path: Path) -> None:
    name = "@fixture/diagram"
    entry = tmp_path / "entry.mjs"
    entry.write_text(f"var load = () => import({json.dumps(name)}); var render = () => 42; export {{load, render}};")
    target = tmp_path / "target.mjs"
    target.write_text("globalThis.evaluated++; export const value = 7;")
    html = tmp_path / "probe.html"
    html.write_text("<!doctype html>")
    for file in [html, entry, target]:
        editor_app.router.routes.insert(0, serve_file(file.name, file))
    async with serve_app_in_loop(editor_app) as origin:
        for mapped in [False, True]:
            async with deterministic_browser_context(
                playwright_driver, viewport={"width": 800, "height": 600}, frozen_now_ms=None
            ) as context:
                page = await context.new_page()
                await page.goto(origin + "/" + html.name)
                if mapped:
                    await page.add_script_tag(type="importmap", content=json.dumps({"imports": {name: "./target.mjs"}}))
                observed = await page.evaluate("""async () => {
                  globalThis.evaluated = 0;
                  const api = await import("./entry.mjs");
                  const mark = globalThis.evaluated;
                  const a = api.load(), b = api.load();
                  const values = await Promise.allSettled([a,b]);
                  const results = values.map(x => x.status === "fulfilled" ? x.value.value : x.reason.name);
                  return [Object.keys(api), mark, a !== b, results, globalThis.evaluated];
                }""")
                assert observed == [
                    ["load", "render"],
                    0,
                    True,
                    [7, 7] if mapped else ["TypeError", "TypeError"],
                    int(mapped),
                ]
                fetched = await page.evaluate(
                    "url => performance.getEntriesByName(url, 'resource').length", origin + "/" + target.name
                )
                assert fetched == int(mapped)
                if not mapped:
                    # A caller that leaves the rejection unhandled exposes the reason
                    # and the actual promise through the browser rejection event.
                    event = await page.evaluate("""async () => {
                      const {load} = await import("./entry.mjs");
                      let pending;
                      const report = new Promise(resolve => addEventListener("unhandledrejection", e => {
                        e.preventDefault(); resolve([e.promise === pending, e.reason.name]);
                      }, {once:true}));
                      pending = load();
                      return report;
                    }""")
                    assert event == [True, "TypeError"]


async def test_native_metadata_preset(playwright_driver: Playwright, editor_app: Starlette, tmp_path: Path) -> None:
    source = tmp_path / "record.mjs"
    source.write_text(
        "var read = () => import.meta.env.MODE; var meta = () => import.meta; "
        "var render = () => 42; export { read, meta, render };"
    )
    editor_app.router.routes.insert(0, serve_file(source.name, source))
    async with (
        serve_app_in_loop(editor_app) as origin,
        deterministic_browser_context(
            playwright_driver, viewport={"width": 800, "height": 600}, frozen_now_ms=None
        ) as context,
    ):
        page = await context.new_page()
        await page.goto(origin)
        observation = await page.evaluate("""async () => {
                const api = await import("/record.mjs");
                const m = api.meta();
                const desc = x => Object.values(Object.getOwnPropertyDescriptors(x)).map(
                    d => [typeof d.value, d.writable, d.enumerable, d.configurable]);
                const initial = [Object.keys(m), desc(m), Object.getPrototypeOf(m) === null,
                    m.url, m.resolve.name, m.resolve.length, m.resolve("./asset.js")];
                let current = {}, calls = 0;
                Object.defineProperty(m, "env", {get() {
                    if (this !== m) throw new Error("wrong getter receiver");
                    calls++; return {MODE: current};
                }});
                const first = api.read(); current = {}; const second = api.read();
                return [Object.keys(api), api.render(), initial, first !== second, second === current, calls];
            }""")
        assert observation == [
            ["meta", "read", "render"],
            42,
            [
                ["url", "resolve"],
                [["string", True, True, True], ["function", True, True, True]],
                True,
                origin + "/record.mjs",
                "resolve",
                1,
                origin + "/asset.js",
            ],
            True,
            True,
            2,
        ]


if __name__ == "__main__":
    pytest_bazel.main()

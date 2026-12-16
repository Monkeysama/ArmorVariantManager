import { computed, onBeforeUnmount, onMounted, shallowRef, watch, type Ref } from 'vue';
import { REFF_UI_VERSION } from '@reff/ui';
import { createEmbeddedTransport, createReffClient, installInputFocusReporter } from '@reff-sdk/index';
import type { Action, Documentation, Imports, MdfPlan, MdfSelection, PaletteAction, PaletteParameters, PaletteTarget, Perform, ShapePreview, Snapshot } from './types';
import { useText } from './i18n';
import { normalizeDocumentation, normalizeImports, normalizePaletteParameters, normalizeSnapshot, withDissolveStyle } from './snapshot';

export function useAvm(helpOpen: Readonly<Ref<boolean>>, materialEditing: Readonly<Ref<boolean>>) {
  const embedded = createEmbeddedTransport();
  const client = createReffClient({
    ...embedded,
    call(method, params) {
      // REFF 1.0.6 treats the select's readonly text input as an IME editor.
      // Leave focus in the list so its first option click reaches WebView2.
      if (method === 'ui.input.focus' && params?.inputId === 'setting-dissolve_style') {
        const input = document.getElementById(params.inputId);
        if (input instanceof HTMLInputElement && input.readOnly) return Promise.resolve({});
      }
      return embedded.call(method, params);
    },
  });
  const stopInput = installInputFocusReporter(client);
  const snapshot = shallowRef<Snapshot | null>(null);
  const { t } = useText(snapshot);
  const busy = shallowRef(false);
  const loading = shallowRef(true);
  const error = shallowRef('');
  const notice = shallowRef('');
  const documentation = shallowRef<Documentation | null>(null);
  const documentationLoading = shallowRef(false);
  const documentationError = shallowRef('');
  const documentationKey = computed(() => snapshot.value ? `${snapshot.value.game}:${snapshot.value.language}` : '');
  const documentationCache = new Map<string, Documentation>();
  let disposed = false;
  let ready = false;
  let actionRevision = 0;
  let read: Promise<void> | undefined;
  let documentationRead: Promise<void> | undefined;
  let importsRead: Promise<Imports> | undefined;
  let activeWrite: Promise<boolean> | undefined;
  let paletteWrites = Promise.resolve(true);
  let timer: number | undefined;

  function refresh() {
    if (disposed || busy.value || read || documentationRead || importsRead || document.hidden || !ready) return;
    const revision = actionRevision;
    const editing = materialEditing.value;
    read = client.call<Snapshot>('monkeysama.avm.snapshot', editing ? { materialEditing: true } : undefined).then(value => {
      if (!disposed && revision === actionRevision && editing === materialEditing.value) snapshot.value = normalizeSnapshot(value);
    }).catch(reason => {
      if (!disposed && revision === actionRevision) error.value = reason instanceof Error ? reason.message : String(reason);
    })
      .finally(() => {
        read = undefined;
        loading.value = false;
        if (editing !== materialEditing.value) void refresh();
      });
    return read;
  }
  watch(materialEditing, () => { void refresh(); });
  function loadDocumentation(retry = false) {
    if (retry) documentationError.value = '';
    if (disposed || !ready || !helpOpen.value || !documentationKey.value || documentation.value || documentationError.value || busy.value || documentationRead || importsRead) return;
    documentationLoading.value = true;
    documentationRead = (async () => {
      await read;
      const key = documentationKey.value;
      try {
        const value = normalizeDocumentation(await client.call<Documentation>('monkeysama.avm.documentation'));
        if (disposed) return;
        documentationCache.set(key, value);
        if (documentationKey.value === key) documentation.value = value;
      } catch (reason) {
        if (!disposed && documentationKey.value === key) documentationError.value = reason instanceof Error ? reason.message : String(reason);
      }
    })().finally(() => {
      documentationRead = undefined;
      documentationLoading.value = false;
      loadDocumentation();
    });
  }
  watch([helpOpen, documentationKey], () => {
    documentation.value = documentationCache.get(documentationKey.value) ?? null;
    documentationError.value = '';
    loadDocumentation();
  });
  function loadImports(): Promise<Imports> {
    if (importsRead) return importsRead;
    importsRead = (async () => {
      await read;
      await documentationRead;
      return normalizeImports(await client.call<Imports>('monkeysama.avm.imports'));
    })().finally(() => { importsRead = undefined; loadDocumentation(); });
    return importsRead;
  }
  async function loadPalette(target: PaletteTarget) {
    const result = normalizePaletteParameters(await client.call<PaletteParameters>('monkeysama.avm.action', {
      kind: 'material-params', materialEditing: true, ...target,
    }));
    return result.bodyId === target.bodyId && result.part === target.part && result.material === target.material
      ? result : { ...target, params: [] };
  }
  // 滑动只发临时值。最终写入等待在途预览，避免较晚返回的请求盖过归还。
  let pendingPreview: Promise<void> | undefined;
  const previewShape: ShapePreview = async params => {
    if (pendingPreview || busy.value || !ready || disposed) return;
    pendingPreview = client.call('monkeysama.avm.action', { ...params, kind: 'shape-preview' })
      .then(() => undefined).catch(reason => { error.value = String(reason); })
      .finally(() => { pendingPreview = undefined; });
    await pendingPreview;
  };
  async function connect() {
    loading.value = true;
    error.value = '';
    try {
      await client.ready();
      await client.call('ui.layout.set', { padding: 0 });
      ready = true;
      await refresh();
    } catch (reason) { error.value = reason instanceof Error ? reason.message : String(reason); }
    finally { loading.value = false; }
  }
  // A reply supersedes any poll started before the action.
  const perform: Perform = action => {
    if (busy.value || !ready || disposed) return Promise.resolve(false);
    activeWrite = writeAction(action);
    return activeWrite;
  };
  async function writeAction(action: Action) {
    const bodyId = snapshot.value?.bodyId ?? '';
    const editing = materialEditing.value;
    busy.value = true;
    actionRevision += 1;
    notice.value = '';
    try {
      await documentationRead;
      await pendingPreview;
      // The picker displays list-read errors; they must not block unrelated writes.
      await importsRead?.catch(() => undefined);
      const params = {
        ...action,
        ...('bodyId' in action || action.kind === 'mode' || action.kind === 'theme' ? {} : { bodyId }),
        ...(editing ? { materialEditing: true } : {}),
      };
      const style = snapshot.value?.game === 'Rise' && action.kind === 'setting' && action.id === 'dissolve_style' && typeof action.value === 'string' ? action.value : undefined;
      const value = await client.call<Snapshot | { saved: boolean }>('monkeysama.avm.action', style === undefined ? params : { ...params, reply: 'ack' });
      if (disposed) return false;
      if ('saved' in value) {
        if (value.saved !== true || style === undefined || !snapshot.value) throw new Error('Invalid AVM setting acknowledgement');
        snapshot.value = withDissolveStyle(snapshot.value, style);
      } else {
        if (editing === materialEditing.value) snapshot.value = normalizeSnapshot(value);
        const mdf = value.mdfResult;
        if (mdf && action.kind === 'material-export') {
          notice.value = `${t(mdf.exact === false ? 'mdfExportPartial' : 'mdfExported')} ${mdf.path}${mdf.reason ? ' · ' + mdf.reason : ''}`;
        } else if (mdf && action.kind === 'material-mdf-save') notice.value = t(mdf.cleared ? 'mdfSavedCleared' : 'mdfSaved');
        else if (mdf && action.kind === 'material-mdf-restore') notice.value = t('mdfRestored');
      }
      error.value = '';
      return true;
    } catch (reason) {
      if (!disposed) error.value = reason instanceof Error ? reason.message : String(reason);
      return false;
    } finally {
      busy.value = false;
      loadDocumentation();
      if (editing !== materialEditing.value) void refresh();
    }
  }
  function performPalette(action: PaletteAction) {
    paletteWrites = paletteWrites.then(async () => {
      while (busy.value && activeWrite) await activeWrite;
      const current = snapshot.value;
      if (!materialEditing.value || !current?.materialEditing || current.bodyId !== action.bodyId
        || current.group !== action.group || current.selectedPreset !== action.preset) return false;
      return perform(action);
    });
    return paletteWrites;
  }
  async function planMdf(selection: MdfSelection) {
    await paletteWrites;
    return client.call<MdfPlan>('monkeysama.avm.action', { kind: 'material-mdf-plan', materialEditing: true, ...selection });
  }
  const visible = () => { if (!document.hidden) void refresh(); };
  onMounted(() => {
    void connect();
    timer = window.setInterval(refresh, 1000);
    document.addEventListener('visibilitychange', visible);
    window.parent.postMessage({ type: 'reff:plugin-ready', pluginId: 'monkeysama.avm', uiVersion: REFF_UI_VERSION, styled: true }, '*');
  });
  onBeforeUnmount(() => {
    disposed = true;
    window.clearInterval(timer);
    document.removeEventListener('visibilitychange', visible);
    stopInput(); client.dispose();
  });
  return { client, previewShape, snapshot, busy, loading, error, notice, perform, connect, documentation, documentationLoading, documentationError, retryDocumentation: () => loadDocumentation(true), loadImports, loadPalette, performPalette, planMdf };
}

import { useCallback, useEffect, useState } from 'react';
import { Eye, FilePenLine, Globe2, Save, Trash2 } from 'lucide-react';
import {verificarHeroPublicado} from '../services/cmsHeroEditor';
import {loadEditorialSnapshot,readPublicEditorial} from '../services/editorialSnapshot';
import {useCmsConfirm} from './CmsConfirmProvider';
import {toast} from 'sonner';
import { webContentDraftService, type BorradorCms } from '../services/webContentDraftService';
import type { SeccionCmsPreview } from '../services/cmsPreview';
import { cargarCamposPromo, extraerCambiosCms, type CamposPromoCms } from '../services/cmsSlideDraft';

import { editorialSections, type EditorialSection, type EditorialGroup } from '../services/editorialCatalog';

const defaultFields = [
  { key: 'titulo', label: 'Título principal', max: 180 },
  { key: 'subtitulo', label: 'Frase resaltada', max: 255 },
  { key: 'contenido', label: 'Presentación institucional', max: 500 },
] as const;
function errorText(e: unknown) {
  if (e && typeof e === 'object' && 'status' in e && e.status === 409) return 'La revisión pública o editorial cambió. Descarta el borrador obsoleto o revisa los cambios antes de crear otro.';
  return e instanceof Error ? e.message : 'No se pudo completar la operación.';
}
function matching(d: BorradorCms, section: SeccionCmsPreview) {
  if (d.tipoObjetivo !== 'PAGINA' || d.idPagina !== section.idPagina || d.estado !== 'EN_EDICION') return false;
  try { const rows = extraerCambiosCms(d.contenidoPendiente); return rows.length === 1 && rows[0].idSeccion === section.idSeccion; } catch { return false; }
}
async function load(code: string) {
  const {sections,drafts}=await loadEditorialSnapshot();
  const section = sections.find(s => s.codigo === code && s.activo && s.visible);
  if (!section) throw new Error('La sección institucional todavía no está habilitada en la base de datos.');
  return { section, drafts: drafts.filter(d => matching(d, section)) };
}
function valid(values: CamposPromoCms, spec: EditorialSection) {
  return defaultFields.every(f => (spec.optional || values[f.key].trim().length > 0) && values[f.key].length <= f.max && !/[<>]/.test(values[f.key]));
}
function EditorialSectionEditor({ canEdit, canPublish, onBlockedChange, spec }: {
  canEdit: boolean; canPublish: boolean; onBlockedChange: (blocked: boolean) => void; spec: EditorialSection;
}) {
  const confirm=useCmsConfirm();
  const fields = defaultFields.map((f,i) => ({...f,label:spec.labels[i]}));
  const [section, setSection] = useState<SeccionCmsPreview | null>(null);
  const [drafts, setDrafts] = useState<BorradorCms[]>([]);
  const [draft, setDraft] = useState<BorradorCms | null>(null);
  const [values, setValues] = useState<CamposPromoCms>({ titulo: '', subtitulo: '', contenido: '' });
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [preview, setPreview] = useState<number | null>(null);
  const [mobile, setMobile] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const [reload, setReload] = useState(0);
  const stored = cargarCamposPromo(section, draft?.contenidoPendiente);
  const dirty = !!section && fields.some(f => values[f.key].trim() !== stored[f.key].trim());
  const different = !!section && fields.some(f => values[f.key].trim() !== (section[f.key] ?? '').trim());
  useEffect(() => { onBlockedChange(dirty || busy); return () => onBlockedChange(false); }, [dirty, busy, onBlockedChange]);
  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    load(spec.code).then(result => {
      if (!active) return;
      setSection(result.section); setDrafts(result.drafts); setDraft(null);
      setValues(cargarCamposPromo(result.section)); setPreview(null);
    }).catch(e => { if (active) { setSection(null); setError(errorText(e)); } })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [reload, spec.code]);
  function selectDraft(id: string) {
    if (busy || dirty || !section) return;
    const selected = drafts.find(d => String(d.idBorrador) === id) ?? null;
    setDraft(selected); setValues(cargarCamposPromo(section, selected?.contenidoPendiente)); setPreview(null); setError(''); setMessage('');
  }
  async function save() {
    if (!canEdit || !section || busy || !dirty || !valid(values, spec)) return;
    const changes = [{ idSeccion: section.idSeccion, titulo: values.titulo.trim(), subtitulo: values.subtitulo.trim(), contenido: values.contenido.trim() }];
    setBusy(true); setError(''); setMessage(''); setPreview(null);
    try {
      const saved = draft ? await webContentDraftService.actualizarPagina(draft.idBorrador, draft.revisionEdicion, changes) : await webContentDraftService.crearPagina(section.idPagina, changes);
      if (!matching(saved, section)) throw new Error('La respuesta del borrador no es consistente. Recarga y revisa tus cambios.');
      setDraft(saved); setValues(cargarCamposPromo(section, saved.contenidoPendiente)); setDrafts(old => [saved, ...old.filter(d => d.idBorrador !== saved.idBorrador)]);
      setMessage('Borrador guardado. El sitio público sigue igual.');toast.success('Borrador guardado');
    } catch (e) { setError(errorText(e)); } finally { setBusy(false); }
  }
  async function discard() {
    if (!canEdit || !draft || busy || !section || !await confirm('¿Descartar este borrador? La página pública no cambiará.')) return;
    setBusy(true); setError(''); setMessage('');
    try {
      await webContentDraftService.descartarPagina(draft.idBorrador, draft.revisionEdicion);
      setDrafts(old => old.filter(d => d.idBorrador !== draft.idBorrador)); setDraft(null); setValues(cargarCamposPromo(section)); setPreview(null);
      setMessage('Borrador descartado.');toast.success('Borrador descartado');
    } catch (e) { setError(errorText(e)); } finally { setBusy(false); }
  }
  async function publish() {
    if (!canPublish || !draft || !section || dirty || !different || !valid(values, spec) || preview !== draft.revisionEdicion || busy || !await confirm('¿Publicar estos cambios en la página web?')) return;
    setBusy(true); setError(''); setMessage('');
    try {
      const result = await webContentDraftService.publicarTextos(draft);
      if (result.idBorrador !== draft.idBorrador || result.idPagina !== section.idPagina || result.revisionAnterior !== draft.revisionBase || result.revisionNueva !== draft.revisionBase + 1) throw new Error('El servidor respondió, pero la confirmación no coincide. Recarga antes de repetir.');
      setDraft(null); setPreview(null); setMessage('Publicación registrada · revisión ' + result.revisionNueva + '.');
      const published=await readPublicEditorial().catch(()=>null);
      if(verificarHeroPublicado(published,result.revisionNueva,[{codigo:spec.code,textos:fields.map(f=>({campo:f.key,nuevo:values[f.key]}))}])){
        toast.success('Contenido publicado correctamente',{description:'Verificado en la API pública.'});
        setMessage('Publicado y verificado en la API pública · revisión '+result.revisionNueva+'.');
      }else{toast.warning('Publicación registrada; verificación pública pendiente');}
      setReload(n => n + 1);
    } catch (e) { setPreview(null); setError(errorText(e)); } finally { setBusy(false); }
  }
  const fieldClass = 'w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900 outline-none focus:ring-2 focus:ring-brand-200 disabled:bg-brand-50';
  const buttonClass = 'inline-flex items-center gap-2 rounded-lg border border-brand-200 px-3 py-2 text-sm font-medium text-brand-800 hover:bg-brand-50 disabled:opacity-40';
  return <section className="space-y-4 rounded-xl border border-brand-100 bg-white p-5 shadow-card sm:p-6">
    <header><p className="text-xs font-semibold uppercase tracking-widest text-brand-500">Contenido editorial</p><h2 className="mt-1 text-xl font-semibold text-brand-900">{spec.label}</h2><p className="mt-1 text-sm text-brand-600">Edita el texto que ven los visitantes. Guarda y revisa antes de publicar.</p></header>
    {loading && <p role="status" className="text-sm text-brand-500">Consultando contenido publicado y tus borradores…</p>}
    {error && <p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-700">{error}</p>}
    {message && <p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-800">{message}</p>}
    {!loading && !section && <button type="button" className={buttonClass} onClick={() => setReload(n => n + 1)}>Reintentar consulta</button>}
    {section && !loading && <>
      <label className="block max-w-lg text-sm font-medium text-brand-800">Cambios guardados<select className={fieldClass} value={draft?.idBorrador ?? ''} disabled={busy || dirty} onChange={e => selectDraft(e.target.value)}><option value="">Contenido publicado / nueva edición</option>{drafts.map(d => <option key={d.idBorrador} value={d.idBorrador}>Borrador #{d.idBorrador} · revisión {d.revisionEdicion}</option>)}</select></label>
      <div className="grid items-start gap-6 xl:grid-cols-2">
        <div className="space-y-4">
          {fields.map(f => <label key={f.key} className="block text-sm font-medium text-brand-800">{f.label}
            {f.key === 'contenido' ? <textarea rows={6} maxLength={f.max} className={fieldClass} value={values[f.key]} disabled={!canEdit || busy} onChange={e => { setValues(v => ({...v, [f.key]:e.target.value})); setPreview(null); }}/> : <input className={fieldClass} maxLength={f.max} value={values[f.key]} disabled={!canEdit || busy} onChange={e => { setValues(v => ({...v,[f.key]:e.target.value})); setPreview(null); }}/>}
            <span className="mt-1 block text-xs font-normal text-brand-500">{values[f.key].length}/{f.max}</span>
          </label>)}
          {!valid(values, spec) && <p className="text-xs text-rose-700">Revisa los campos obligatorios y sus límites. No se permiten etiquetas HTML.</p>}
          <div className="flex flex-wrap gap-2">
            <button type="button" className="inline-flex items-center gap-2 rounded-lg bg-brand-900 px-4 py-2 text-sm font-semibold text-white disabled:opacity-40" disabled={!canEdit || !dirty || !valid(values, spec) || busy} onClick={() => void save()}><Save size={16}/> Guardar borrador</button>
            <button type="button" className={buttonClass} disabled={!dirty || busy} onClick={() => { setValues(stored); setPreview(null); }}>Deshacer cambios sin guardar</button>
            {draft && <button type="button" className={buttonClass} disabled={!canEdit || busy} onClick={() => void discard()}><Trash2 size={16}/> Descartar borrador</button>}
          </div>
        </div>
        <aside className="space-y-3 rounded-xl border border-brand-100 bg-brand-50/40 p-4">
          <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="flex items-center gap-2 text-sm font-semibold text-brand-900"><Eye size={17}/> Vista previa de la sección</h3><div className="flex gap-1"><button type="button" aria-pressed={!mobile} className={buttonClass} onClick={() => setMobile(false)}>PC</button><button type="button" aria-pressed={mobile} className={buttonClass} onClick={() => setMobile(true)}>Móvil</button></div></div>
          <div className={'mx-auto rounded-[24px] bg-[#102923] p-5 text-white ' + (mobile ? 'max-w-[320px]' : 'w-full')}>
            <p className="text-xs font-bold uppercase tracking-widest text-emerald-300">{spec.label}</p>
            <h3 className="mt-3 break-words text-2xl font-bold">{values.titulo} <span className="text-emerald-300">{values.subtitulo}</span></h3>
            <p className="mt-4 whitespace-pre-wrap break-words text-sm leading-relaxed text-slate-200">{values.contenido}</p>
          </div>
          <p className="text-xs text-brand-500">Vista de los valores guardados; la composición pública depende de la sección seleccionada.</p>
          <details className="rounded-lg border border-brand-100 bg-white p-3"><summary className="cursor-pointer text-sm font-medium text-brand-800">Comparar con la versión publicada</summary>{fields.map(f => <p key={f.key} className="mt-3 whitespace-pre-wrap break-words text-sm text-brand-700"><strong>{f.label}:</strong> {section[f.key]}</p>)}</details>
          <button type="button" className={buttonClass} disabled={!draft || dirty || !different || !valid(values, spec) || busy} onClick={() => setPreview(draft?.revisionEdicion ?? null)}><FilePenLine size={16}/> Confirmar revisión del borrador</button>
          <button type="button" className="inline-flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 text-sm font-semibold text-white disabled:opacity-40" disabled={!canPublish || !draft || dirty || !different || preview !== draft.revisionEdicion || busy} onClick={() => void publish()}><Globe2 size={16}/> Publicar</button>
          {!canPublish && <p className="text-xs text-brand-500">La publicación no está habilitada para esta sesión o entorno.</p>}
        </aside>
      </div>
    </>}
  </section>;
}

export function HomeInstitutionalEditor({ group = 'somos', canEdit, canPublish, onBlockedChange }: { group?: EditorialGroup; canEdit:boolean; canPublish:boolean; onBlockedChange:(blocked:boolean)=>void }) {
 const sections=editorialSections.filter(s=>s.group===group);
 const [code,setCode]=useState(sections[0]?.code??'');
 const [blocked,setBlocked]=useState(false);
 const reportBlocked=useCallback((value:boolean)=>{setBlocked(value);onBlockedChange(value)},[onBlockedChange]);
 const selected=sections.find(s=>s.code===code)??sections[0];
 if(!selected)return null;
 return <div className="space-y-3">
   {sections.length>1&&<label className="block rounded-xl border border-brand-100 bg-white p-4 text-sm font-medium">Sección a editar<select className="mt-2 block w-full rounded-lg border border-brand-200 p-2" disabled={blocked} value={selected.code} onChange={e=>setCode(e.target.value)}>{sections.map(s=><option key={s.code} value={s.code}>{s.label}</option>)}</select></label>}
   {group==='contacto'&&<p className="rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm">Confirma que los canales de atención actuales son oficiales antes de publicar. Las redes sin URL no aparecen en el sitio.</p>}
   <EditorialSectionEditor key={selected.code} spec={selected} canEdit={canEdit} canPublish={canPublish} onBlockedChange={reportBlocked}/>
 </div>;
}

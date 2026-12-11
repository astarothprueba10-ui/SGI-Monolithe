import { useEffect, useState } from 'react';
import { ArrowRight, Building2, FilePenLine, Globe2, Images, LayoutDashboard, RefreshCw, AlertCircle, BookOpen, ContactRound, Settings, History } from 'lucide-react';
import { webContentDraftService, type BorradorCms, type ProyectoVisibilidadCms } from '../services/webContentDraftService';

export type WebWorkspace = 'inicio' | 'proyectos' | 'galeria' | 'somos' | 'valores' | 'nosotros' | 'contacto' | 'configuracion';
type Result<T> = { status: 'loading' } | { status: 'error' } | { status: 'ready'; data: T };

export function WebContentOverview({ canManageProjects, onOpen }: {
  canManageProjects: boolean;
  onOpen: (workspace: WebWorkspace) => void;
}) {
  const [drafts, setDrafts] = useState<Result<BorradorCms[]>>({ status: 'loading' });
  const [projects, setProjects] = useState<Result<ProyectoVisibilidadCms[]>>({ status: 'loading' });
  const [refresh, setRefresh] = useState(0);

  useEffect(() => {
    let active = true;
    setDrafts({ status: 'loading' });
    webContentDraftService.listar().then(data => {
      if (active) setDrafts({ status: 'ready', data });
    }).catch(() => {
      if (active) setDrafts({ status: 'error' });
    });
    return () => { active = false; };
  }, [refresh]);

  useEffect(() => {
    if (!canManageProjects) return;
    let active = true;
    setProjects({ status: 'loading' });
    webContentDraftService.listarProyectosVisibilidad().then(data => {
      if (active) setProjects({ status: 'ready', data });
    }).catch(() => {
      if (active) setProjects({ status: 'error' });
    });
    return () => { active = false; };
  }, [refresh, canManageProjects]);

  const ownDrafts = drafts.status === 'ready' ? drafts.data.filter(d => d.estado === 'EN_EDICION') : null;
  const projectList = canManageProjects && projects.status === 'ready' ? projects.data : null;
  const modules = [
    { id: 'inicio' as const, icon: Globe2, title: 'Página de inicio', detail: 'Portada, mensajes promocionales y fotografías del carrusel.', color: 'bg-emerald-50 text-emerald-700' },
    { id: 'somos' as const, icon: BookOpen, title: 'Somos MONOLITHE', detail: 'Edita el título, énfasis y presentación institucional que aparecen en Inicio.', color: 'bg-amber-50 text-amber-700' },
    { id: 'valores' as const, icon: BookOpen, title: 'Propuestas de valor', detail: 'Gestiona las cuatro tarjetas de Inicio.', color: 'bg-emerald-50 text-emerald-700' },
    { id: 'nosotros' as const, icon: BookOpen, title: 'Nosotros', detail: 'Portada, historia, misión, visión y valores corporativos.', color: 'bg-amber-50 text-amber-700' },
    { id: 'contacto' as const, icon: ContactRound, title: 'Contacto y redes sociales', detail: 'Canales oficiales, horarios, oficina y redes.', color: 'bg-sky-50 text-sky-700' },
    { id: 'configuracion' as const, icon: Settings, title: 'Configuración web y SEO', detail: 'Identidad, imágenes institucionales, buscadores y pie de página.', color: 'bg-violet-50 text-violet-700' },
    ...(canManageProjects ? [{ id: 'proyectos' as const, icon: Building2, title: 'Proyectos inmobiliarios', detail: 'Controla qué proyectos del inventario se muestran en el sitio.', color: 'bg-sky-50 text-sky-700' }] : []),
    { id: 'galeria' as const, icon: Images, title: 'Biblioteca multimedia', detail: 'Fotografías, renders y áreas a disfrutar por proyecto.', color: 'bg-violet-50 text-violet-700' },
  ];
  return <div className="space-y-6">
    <section className="overflow-hidden rounded-2xl bg-brand-900 p-6 text-white shadow-sm sm:p-8">
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div><p className="flex items-center gap-2 text-xs font-semibold uppercase tracking-widest text-brand-200"><LayoutDashboard size={16}/> Administración de contenidos</p>
          <h2 className="mt-3 text-2xl font-bold sm:text-3xl">Tu página web, desde un solo lugar</h2>
          <p className="mt-2 max-w-2xl text-sm leading-relaxed text-brand-100">Gestiona el contenido comercial sin modificar el inventario ni el código. Revisa los borradores antes de publicar y confirma los cambios de imágenes.</p>
        </div>
        <button type="button" onClick={() => setRefresh(n => n + 1)} disabled={drafts.status === 'loading' || (canManageProjects && projects.status === 'loading')} className="flex items-center gap-2 rounded-lg border border-white/40 px-3 py-2 text-sm font-medium hover:bg-white/10 disabled:opacity-50"><RefreshCw size={16}/> Actualizar resumen</button>
      </div>
    </section>
    <div className="grid gap-3 sm:grid-cols-2">
      <article className="rounded-xl border border-brand-100 bg-white p-5 shadow-card">
        <FilePenLine size={23} className="text-amber-600"/><p className="mt-3 text-sm text-brand-600">Mis borradores en edición</p>
        <p className="mt-1 text-3xl font-semibold text-brand-900">{ownDrafts === null ? '—' : ownDrafts.length}</p>
        {drafts.status === 'error' ? <p role="alert" className="mt-2 flex items-center gap-1 text-xs text-red-700"><AlertCircle size={14}/> No se pudo consultar. Actualiza el resumen.</p> : <p className="mt-2 text-xs text-brand-500">{ownDrafts ? ownDrafts.filter(d => d.tipoObjetivo === 'PAGINA').length + ' de páginas · ' + ownDrafts.filter(d => d.tipoObjetivo === 'VISIBILIDAD_PROYECTO').length + ' de visibilidad' : 'Consultando tus cambios guardados…'}</p>}
      </article>
      {canManageProjects && <article className="rounded-xl border border-brand-100 bg-white p-5 shadow-card">
        <Building2 size={23} className="text-sky-700"/><p className="mt-3 text-sm text-brand-600">Proyectos visibles en el sitio</p>
        <p className="mt-1 text-3xl font-semibold text-brand-900">{projectList === null ? '—' : projectList.filter(p => p.visiblePublico).length}</p>
        {projects.status === 'error' ? <p role="alert" className="mt-2 text-xs text-red-700">No se pudo consultar el catálogo.</p> : <p className="mt-2 text-xs text-brand-500">{projectList ? 'De ' + projectList.length + ' proyectos del catálogo de visibilidad' : 'Consultando proyectos…'}</p>}
      </article>}
    </div>
    <section aria-label="Editores disponibles">
      <h2 className="mb-3 text-base font-semibold text-brand-900">Contenido de la página web</h2>
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
        {modules.map(({ id, icon: Icon, title, detail, color }) => <button key={id} type="button" onClick={() => onOpen(id)} className="group flex min-w-0 flex-col items-start gap-3 rounded-xl border border-brand-100 bg-white p-5 text-left shadow-card transition hover:border-brand-500 focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-700">
          <div className="flex w-full items-center justify-between"><span className={'rounded-xl p-3 ' + color}><Icon size={24}/></span><ArrowRight size={19} className="text-brand-500 transition group-hover:translate-x-1"/></div>
          <span className="font-semibold text-brand-900">{title}</span><span className="text-sm leading-relaxed text-brand-600">{detail}</span>
        </button>)}
      </div>
    </section>
    <section className="rounded-xl border border-brand-100 bg-white p-5">
      <h2 className="text-sm font-semibold text-brand-900">Siguientes editores</h2>
      <p className="mt-1 text-xs text-brand-500">Aún no habilitados para edición. Se incorporarán con sus controles de persistencia y publicación.</p>
      <div className="mt-4 flex items-center gap-3 rounded-lg bg-brand-50 p-3 text-sm"><History size={18}/> Historial integral de publicaciones</div>
    </section>
  </div>;
}

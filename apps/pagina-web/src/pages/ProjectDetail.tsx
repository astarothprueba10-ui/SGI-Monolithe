import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import {
  ArrowUpRightIcon,
  CheckIcon,
  FileTextIcon,
  MapIcon,
  MapPinIcon,
  MessageCircleIcon,
  ShieldCheckIcon
} from 'lucide-react';
import { Badge, Breadcrumbs, Modal, SectionHeading, Tabs, statusTone } from '../components/ui/Primitives';
import { AnchorButton, Button, LinkButton } from '../components/ui/Button';
import { EmptyState } from '../components/ui/Feedback';
import { LeadForm } from '../components/public/LeadForm';
import { PublicLotMap } from '../components/public/PublicLotMap';
import { getProject } from '../data/projects';
import { obtenerProyectoPublicoPorCodigo, type ProyectoDto } from '../services/api';
import type { Project } from '../types/content';
import {useContactInfo} from '../contexts/EditorialContext';
import {useProjectMedia,projectGallery} from '../hooks/useProjectMedia';

const docs = [
  {
    name: 'Plano general del proyecto',
    meta: 'Disponible mediante asesor'
  },
  {
    name: 'Información de lotes',
    meta: 'Consulta disponibilidad actual'
  },
  {
    name: 'Información comercial',
    meta: 'Precios y alternativas de financiamiento'
  }
];

export function ProjectDetail() {
  const { slug = '' } = useParams();
  const [dto, setDto] = useState<ProyectoDto | null>(null);
  const media=useProjectMedia(dto?.idProyecto??0);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState(false);

  useEffect(() => {
    let vigente = true;
    // Los enlaces antiguos de Los Cocos siguen siendo válidos, pero solamente
    // cuando el CMS confirma que el proyecto oficial continúa publicado.
    const codigo = slug === 'condominio-campestre-los-cocos' ? 'PROY-001' : slug.toUpperCase();
    setDto(null);
    setCargando(true);
    setError(false);
    obtenerProyectoPublicoPorCodigo(codigo)
      .then((resultado) => { if (vigente) setDto(resultado); })
      .catch(() => { if (vigente) setError(true); })
      .finally(() => { if (vigente) setCargando(false); });
    return () => { vigente = false; };
  }, [slug]);

  useEffect(()=>{
    if(!dto)return;
    const title=document.title;
    const meta=document.querySelector<HTMLMetaElement>('meta[name="description"]');
    const previous=meta?.content;
    document.title=(dto.nombreComercial||dto.nombre)+' | MONOLITHE';
    if(meta)meta.content=(dto.resumenComercial||dto.descripcion||'Conoce el proyecto inmobiliario y solicita información vigente.').slice(0,160);
    return()=>{document.title=title;if(meta&&previous!==undefined)meta.content=previous;};
  },[dto]);

  if (cargando) return <div className="shell py-24">Cargando proyecto...</div>;
  if (error) return <div className="shell py-24">No se pudo consultar el proyecto. Inténtalo nuevamente.</div>;
  if (!dto) {
    return (
      <div className="shell py-24">
        <EmptyState
          title="No encontramos este proyecto"
          description="Es posible que el enlace haya cambiado o que el proyecto ya no esté publicado."
          action={<LinkButton to="/proyectos">Ver todos los proyectos</LinkButton>} />
      </div>
    );
  }

  // La página detallada heredada contiene descripciones específicas de Los Cocos.
  // Nunca debe reutilizarse para otros proyectos.
  const plantilla = dto.codigo === 'PROY-001' ? getProject('condominio-campestre-los-cocos') : undefined;
  if (!plantilla) return <DetalleProyectoGeneral proyecto={dto} gallery={projectGallery(media.items,dto.idProyecto)}/>;

  const proyectoValidado: Project = {
    ...plantilla,
    gallery:[...((media.managed&&!media.managed.includes('GALERIA'))?plantilla.gallery:projectGallery(media.items,dto.idProyecto,'GALERIA')),...projectGallery(media.items,dto.idProyecto,'AREA')],
    cover:projectGallery(media.items,dto.idProyecto,'GALERIA')[0]?.src??(media.managed&&!media.managed.includes('GALERIA')?plantilla.cover:''),
    name: dto.nombreComercial || dto.nombre,
    description: dto.descripcionComercial || dto.descripcion || plantilla.description,
    shortDescription: dto.resumenComercial || dto.descripcion || 'Solicita información comercial actualizada al asesor.',
    status: 'Estado por confirmar',
    areaFrom: dto.areaTotal != null ? `${dto.areaTotal} m²` : 'Consultar área',
    areaLabel: 'Área total',
    priceFrom: 'Consultar precio',
    financing: {
      cash: 'Consultar precio',
      downPayment: 'Consultar con un asesor',
      months: 'Consultar con un asesor',
      note: 'Consulta con un asesor las condiciones comerciales vigentes.'
    },
    highlights: [],
    location: [dto.distrito, dto.provincia, dto.departamento].filter(Boolean).join(', ') || 'Ubicación por confirmar'
  };
  return <DetalleProyectoLosCocos project={proyectoValidado} idProyecto={dto.idProyecto} />;
}

/** Ficha para proyectos sin presentación editorial propia: solo datos oficiales. */
function DetalleProyectoGeneral({ proyecto,gallery }: { proyecto: ProyectoDto;gallery:Project['gallery'] }) {
 const contactInfo=useContactInfo();
  return (
    <>
    <div className="shell py-16 lg:py-24">
      <Breadcrumbs items={[{ label: 'Inicio', to: '/' }, { label: 'Proyectos', to: '/proyectos' }, { label: proyecto.nombre }]} />
      <div className="mt-8 grid gap-10 lg:grid-cols-[1fr_1fr]">
        <div>
          <h1 className="font-display text-4xl text-night">{proyecto.nombreComercial || proyecto.nombre}</h1>
          <p className="mt-4 text-muted">{[proyecto.distrito, proyecto.provincia, proyecto.departamento].filter(Boolean).join(', ')}</p>
          {(proyecto.descripcionComercial||proyecto.descripcion) && <p className="mt-6 leading-relaxed text-muted">{proyecto.descripcionComercial||proyecto.descripcion}</p>}
          {proyecto.areaTotal != null && <p className="mt-6 font-semibold text-night">Área total del proyecto: {proyecto.areaTotal} m²</p>}
          <p className="mt-6 text-sm text-muted">Consulta los precios, lotes disponibles y condiciones comerciales con un asesor.</p>
          <AnchorButton href={contactInfo.whatsappUrl} target="_blank" variant="secondary" className="mt-6">
            <MessageCircleIcon className="h-4 w-4" /> Hablar con un asesor
          </AnchorButton>
        </div>
        <LeadForm idProyecto={proyecto.idProyecto} />
      </div>
    </div>
    {gallery.length>0&&<section className="shell py-10"><SectionHeading eyebrow="Galería" title="Fotografías y áreas comunes"/><div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">{gallery.map(g=><figure key={g.src} className="overflow-hidden rounded-xl border border-line"><img src={g.src} alt={g.caption} loading="lazy" className="aspect-[4/3] w-full object-cover"/><figcaption className="p-3 text-sm text-muted">{g.caption}</figcaption></figure>)}</div></section>}
    <PublicLotMap key={proyecto.idProyecto} idProyecto={proyecto.idProyecto}/>
    </>
  );
}

function DetalleProyectoLosCocos({ project, idProyecto }: { project: Project; idProyecto: number }) {
 const contactInfo=useContactInfo();
  const [activeImg, setActiveImg] = useState(0);
  const [tab, setTab] = useState('todos');
  const [modalOpen, setModalOpen] = useState(false);

  const galleryFilters: Record<string, (caption: string) => boolean> = {
    todos: () => true,
    render: (c) => /render|masterplan/i.test(c),
    terreno: (c) => /terreno|aérea|aerea|vista/i.test(c),
    comunes: (c) => /parque|parrilla|cancha|pórtico|portico|área|area/i.test(c)
  };

  const galleryTabs = [
    { id: 'todos', label: 'Todo', count: project.gallery.length },
    { id: 'render', label: 'Renders', count: project.gallery.filter((g) => galleryFilters.render(g.caption)).length },
    { id: 'terreno', label: 'Terreno', count: project.gallery.filter((g) => galleryFilters.terreno(g.caption)).length },
    { id: 'comunes', label: 'Áreas comunes', count: project.gallery.filter((g) => galleryFilters.comunes(g.caption)).length }];


  const visibleGallery = project.gallery.filter((g) => galleryFilters[tab](g.caption));
  const mainImage = visibleGallery[0] ?? project.gallery[0];
  const shown = project.gallery[activeImg] && galleryFilters[tab](project.gallery[activeImg].caption) ?
    project.gallery[activeImg] :
    mainImage;

  return (
    <>
      {/* Hero del proyecto */}
      <section className="relative isolate overflow-hidden bg-night">
        {project.cover&&<img
          src={project.cover}
          alt={`Vista general de ${project.name}`}
          className="absolute inset-0 h-full w-full object-cover opacity-40" />}

        <div className="absolute inset-0 bg-night/65" aria-hidden="true" />
        <div className="shell relative py-14 lg:py-20">
          <Breadcrumbs
            light
            items={[
              { label: 'Inicio', to: '/' },
              { label: 'Proyectos', to: '/proyectos' },
              { label: project.name }]
            } />

          <div className="mt-8 flex flex-col gap-10 lg:flex-row lg:items-start lg:justify-between">
            <div className="max-w-2xl">
              <Badge tone={statusTone(project.status)}>{project.status}</Badge>
              <h1 className="mt-4 font-display text-4xl leading-[1.1] text-white sm:text-5xl">
                {project.name}
              </h1>
              <p className="mt-4 flex items-center gap-2 text-[15px] text-white/75">
                <MapPinIcon className="h-4 w-4 text-gold" />
                {project.location}
              </p>
              <div className="mt-8 flex flex-col gap-3 sm:flex-row">
                <a href="#plano-lotes" className="inline-flex min-h-12 items-center justify-center gap-2 rounded-xl border border-white/35 px-5 py-3 font-semibold text-white hover:bg-white/10"><MapIcon size={18}/> Ver lotes disponibles</a>
                <Button size="lg" onClick={() => setModalOpen(true)}>
                  Solicitar información
                </Button>
                <AnchorButton
                  href={contactInfo.whatsappUrl}
                  target="_blank"
                  size="lg"
                  variant="secondary"
                  className="border-white/35 bg-transparent text-white hover:border-white hover:bg-white hover:text-night">

                  <MessageCircleIcon className="h-4 w-4" />
                  Hablar con un asesor
                </AnchorButton>
              </div>
            </div>

            <div className="order-first w-full max-w-[480px] lg:order-none lg:shrink-0"><LeadForm idProyecto={idProyecto}/><dl className="mt-4 grid grid-cols-2 gap-x-6 gap-y-5 rounded-2xl border border-white/15 bg-night/60 p-5 backdrop-blur">
              <div>
                <dt className="text-[11px] uppercase tracking-wide text-white/50">{project.areaLabel ?? 'Área total'}</dt>
                <dd className="mt-1 font-display text-2xl text-white">{project.areaFrom}</dd>
              </div>
              <div>
                <dt className="text-[11px] uppercase tracking-wide text-white/50">Precio vigente</dt>
                <dd className="mt-1 font-display text-2xl text-gold-400">{project.priceFrom}</dd>
              </div>
              <div>
                <dt className="text-[11px] uppercase tracking-wide text-white/50">Inicial (si aplica)</dt>
                <dd className="mt-1 text-[15px] font-semibold text-white">
                  {project.financing.downPayment}
                </dd>
              </div>
              <div>
                <dt className="text-[11px] uppercase tracking-wide text-white/50">Plazo (si aplica)</dt>
                <dd className="mt-1 text-[15px] font-semibold text-white">{project.financing.months}</dd>
              </div>
            </dl></div>
          </div>
        </div>
      </section>

      <PublicLotMap key={idProyecto} idProyecto={idProyecto}/>

      {/* Galería */}
      <section className="bg-white py-16 lg:py-20">
        <div className="shell">
          <div className="flex flex-col gap-5 lg:flex-row lg:items-end lg:justify-between">
            <SectionHeading eyebrow="Galería" title="Así se ve el proyecto" />
            <Tabs tabs={galleryTabs} active={tab} onChange={setTab} />
          </div>

          {shown?<div className="mt-10 grid gap-4 lg:grid-cols-[2.2fr_1fr]">
            <figure className="overflow-hidden rounded-2xl bg-bone">
              <img
                src={shown.src}
                alt={shown.caption}
                className="aspect-[16/10] w-full object-cover" />

              <figcaption className="px-5 py-3 text-sm text-muted">{shown.caption}</figcaption>
            </figure>
            <ul className="grid grid-cols-3 gap-3 lg:grid-cols-2">
              {visibleGallery.map((g) =>
                <li key={g.src + g.caption}>
                  <button
                    type="button"
                    onClick={() => setActiveImg(project.gallery.indexOf(g))}
                    aria-label={`Ver ${g.caption}`}
                    aria-current={g.src === shown.src}
                    className={
                      'block w-full overflow-hidden rounded-xl border-2 transition-colors duration-150 ease-out ' + (
                        g.src === shown.src ? 'border-gold' : 'border-transparent hover:border-line')
                    }>

                    <img src={g.src} alt={g.caption} className="aspect-[4/3] w-full object-cover" />
                  </button>
                </li>
              )}
            </ul>
          </div>:<p className="mt-6 text-muted">Fotografías pendientes de publicación.</p>}
        </div>
      </section>

      {/* Información + tarjeta comercial */}
      <section className="bg-bone py-16 lg:py-24" id="financiamiento">
        <div className="shell grid gap-12 lg:grid-cols-[1.4fr_1fr] lg:items-start">
          <div>
            <SectionHeading eyebrow="Información principal" title="Sobre el proyecto" />
            <p className="mt-6 text-[15px] leading-relaxed text-muted">{project.description}</p>

            <ul className="mt-8 grid gap-3 sm:grid-cols-2">
              {project.highlights.map((h) =>
                <li key={h} className="flex items-center gap-3 rounded-lg border border-line bg-white px-4 py-3">
                  <CheckIcon className="h-4 w-4 shrink-0 text-brand" />
                  <span className="text-sm font-medium text-night">{h}</span>
                </li>
              )}
            </ul>
          </div>

          <aside className="sticky top-28 rounded-2xl border border-line bg-white p-7 shadow-lift">
            <p className="text-[11px] font-semibold uppercase tracking-[0.16em] text-gold-600">
              Precio y financiamiento
            </p>
            <p className="mt-3 font-display text-4xl text-night">{project.financing.cash}</p>
            <p className="mt-1 text-sm text-muted">Consulta la cotización vigente</p>

            <dl className="mt-7 space-y-4 border-t border-line pt-6 text-sm">
              <div className="flex items-center justify-between gap-4">
                <dt className="text-muted">Pago inicial (si aplica)</dt>
                <dd className="font-semibold text-night">{project.financing.downPayment}</dd>
              </div>
              <div className="flex items-center justify-between gap-4">
                <dt className="text-muted">Alternativas de pago</dt>
                <dd className="font-semibold text-night">Consultar con un asesor</dd>
              </div>
              <div className="flex items-center justify-between gap-4">
                <dt className="text-muted">Plazo (si aplica)</dt>
                <dd className="font-semibold text-brand">{project.financing.months}</dd>
              </div>
            </dl>

            <p className="mt-5 rounded-lg bg-bone px-4 py-3 text-[13px] leading-relaxed text-muted">
              {project.financing.note}
            </p>

            <Button className="mt-6 w-full" size="lg" onClick={() => setModalOpen(true)}>
              Solicitar información
            </Button>
            <AnchorButton
              href={contactInfo.whatsappUrl}
              target="_blank"
              variant="secondary"
              className="mt-3 w-full">

              <MessageCircleIcon className="h-4 w-4 text-brand" />
              Hablar con un asesor
            </AnchorButton>
          </aside>
        </div>
      </section>

      {/* Seguridad registral */}
      <section className="bg-night py-16 lg:py-20">
        <div className="shell">
          <div className="grid gap-10 lg:grid-cols-[0.8fr_1.2fr] lg:items-center">
            <div className="flex h-20 w-20 items-center justify-center rounded-2xl bg-gold/10">
              <ShieldCheckIcon
                className="h-10 w-10 text-gold"
                strokeWidth={1.4}
              />
            </div>

            <div>
              <p className="text-[11px] font-semibold uppercase tracking-[0.18em] text-gold">
                Seguridad registral
              </p>

              <h2 className="mt-3 max-w-3xl font-display text-3xl leading-tight text-white sm:text-4xl">
                Consulta la situación registral del lote
              </h2>

              <p className="mt-5 max-w-3xl text-[15px] leading-relaxed text-white/70">
                Solicita al asesor la documentación registral correspondiente al
                lote de tu interés y confirma la información directamente con
                las entidades competentes antes de adquirirlo.
              </p>

              <ul className="mt-7 grid gap-3 sm:grid-cols-3">
                <li className="flex items-center gap-3 rounded-xl border border-white/10 bg-white/[0.04] px-4 py-4">
                  <CheckIcon className="h-4 w-4 shrink-0 text-gold" />
                  <span className="text-sm text-white">
                    Situación del lote
                  </span>
                </li>

                <li className="flex items-center gap-3 rounded-xl border border-white/10 bg-white/[0.04] px-4 py-4">
                  <CheckIcon className="h-4 w-4 shrink-0 text-gold" />
                  <span className="text-sm text-white">
                    Documentos registrales
                  </span>
                </li>

                <li className="flex items-center gap-3 rounded-xl border border-white/10 bg-white/[0.04] px-4 py-4">
                  <CheckIcon className="h-4 w-4 shrink-0 text-gold" />
                  <span className="text-sm text-white">
                    Verificación de antecedentes
                  </span>
                </li>
              </ul>
            </div>
          </div>
        </div>
      </section>

      {/* Beneficios y servicios */}
      <section className="bg-white py-16 lg:py-24">
        <div className="shell">
          <SectionHeading
            eyebrow="Beneficios y servicios"
            title="Consulta los servicios disponibles"
            description="Confirma con un asesor qué servicios, áreas comunes y condiciones están aprobados para el proyecto." />

          <LinkButton to="/contacto" className="mt-8" size="lg">
            Solicitar información del proyecto
          </LinkButton>
        </div>
      </section>

      {/* Ubicación + documentos */}
      <section className="bg-bone py-16 lg:py-24">
        <div className="shell grid gap-10 lg:grid-cols-[1.5fr_1fr]">
          <div>
            <SectionHeading eyebrow="Ubicación" title="Cómo llegar a Los Cocos" />
            <div className="mt-8 overflow-hidden rounded-2xl border border-line bg-white">
              <div className="flex h-72 flex-col items-center justify-center bg-night/[0.04] text-center">
                <MapIcon className="h-9 w-9 text-gold" strokeWidth={1.4} />
                <p className="mt-3 text-sm font-semibold text-night">Mapa interactivo</p>
                <p className="mt-1 max-w-xs text-[13px] text-muted">
                  Espacio reservado para la integración del mapa con la ubicación exacta del
                  proyecto.
                </p>
              </div>
              <div className="flex flex-col gap-4 border-t border-line p-5 sm:flex-row sm:items-center sm:justify-between">
                <div>
                  <p className="text-sm font-semibold text-night">{project.location}</p>
                  <p className="mt-0.5 text-[13px] text-muted">
                    Consulta la ruta y el tiempo de traslado con un asesor.
                  </p>
                </div>
                <LinkButton to="/contacto" variant="secondary" size="sm">
                  Solicitar ubicación
                </LinkButton>
              </div>
            </div>
          </div>

          <div>
            <SectionHeading eyebrow="Planos e información" title="Documentos del proyecto" />
            <ul className="mt-8 space-y-3">
              {docs.map((d) =>
                <li key={d.name}>
                  <button
                    type="button"
                    onClick={() => setModalOpen(true)}
                    className="flex w-full items-center gap-4 rounded-xl border border-line bg-white p-4 text-left transition-colors duration-150 ease-out hover:border-night/30">

                    <FileTextIcon className="h-5 w-5 shrink-0 text-brand" strokeWidth={1.6} />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm font-semibold text-night">{d.name}</span>
                      <span className="block text-xs text-muted">{d.meta}</span>
                    </span>
                    <MessageCircleIcon className="h-4 w-4 text-muted" />
                  </button>
                </li>
              )}
            </ul>
            <Link
              to="/contacto"
              className="mt-6 inline-flex items-center gap-2 text-sm font-semibold text-night hover:text-brand">

              Consultar con un asesor
              <ArrowUpRightIcon className="h-4 w-4" />
            </Link>
          </div>
        </div>
      </section>

      {/* Contacto */}
      <section className="bg-white py-16 lg:py-24">
        <div className="shell grid gap-12 lg:grid-cols-[1fr_1.1fr] lg:items-start">
          <SectionHeading
            eyebrow="Contacto"
            title="Encuentra el lote ideal para ti"
            description="Solicita información sobre disponibilidad de lotes, precios vigentes, visitas al proyecto y alternativas de financiamiento."/>
          <LeadForm idProyecto={idProyecto} />
        </div>
      </section>

      <Modal
        open={modalOpen}
        onClose={() => setModalOpen(false)}
        title="Solicitar información"
        description={`Déjanos tus datos y un asesor te contactará sobre ${project.name}.`}>

        <LeadForm compact idProyecto={idProyecto} />
      </Modal>
    </>);

}
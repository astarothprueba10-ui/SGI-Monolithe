import { useEffect, useState } from 'react';
import { ChevronLeftIcon, ChevronRightIcon } from 'lucide-react';
import { LeadForm } from '../public/LeadForm';
import { LinkButton } from '../ui/Button';
import { IMAGES } from '../../data/projects';
import { cn } from '../../utils/cn';
import { usePublicProjects } from '../../contexts/PublicProjectsContext';
import { obtenerSlidesCmsPublicados, heroPublicadoHabilitado, promocionesCmsHabilitadas, resolverSlidesCmsVisibles, type SlidesCmsPublicados } from '../../services/publicHero';

const slides = [
  {
    image: IMAGES.heroAerial,
    eyebrow: 'Proyectos inmobiliarios · Chiclayo',
    title: 'Invierte hoy en el lugar donde construirás tu futuro',
    text: 'Conoce nuestras propuestas inmobiliarias y solicita información comercial vigente.'
  },
  {
    image: IMAGES.heroAvenue,
    eyebrow: 'Condominio Campestre Los Cocos',
    title: 'Conoce nuestra propuesta inmobiliaria en Picsi',
    text: 'Consulta con un asesor las características, servicios y disponibilidad del proyecto.'
  },
  {
    image: IMAGES.heroHouse,
    eyebrow: 'Información comercial',
    title: 'Consulta las opciones de adquisición del proyecto',
    text: 'Solicita los precios y las condiciones de pago vigentes a un asesor.'
  }
];


export function HeroCarousel() {
  const [slidesCms, setSlidesCms] = useState<SlidesCmsPublicados | null>(null);

  useEffect(() => {
    // Apagado por defecto: no cambia el sitio público hasta la activación controlada.
    if (!heroPublicadoHabilitado(import.meta.env.VITE_CMS_HERO_PUBLICADO_ENABLED)) return;
    const controller = new AbortController();
    obtenerSlidesCmsPublicados(import.meta.env.VITE_API_URL || 'http://localhost:8082', controller.signal)
      .then((cms) => { if (!controller.signal.aborted) setSlidesCms(cms); })
      .catch(() => { /* Fallo de consulta: conserva el contenido visible anterior. */ });
    return () => controller.abort();
  }, []);

  const { proyectos } = usePublicProjects();
  const publicado = proyectos.some((p) => p.codigo === 'PROY-001');
  const promosHabilitadas = promocionesCmsHabilitadas(import.meta.env.VITE_CMS_HERO_PUBLICADO_ENABLED,
    import.meta.env.VITE_CMS_HERO_PROMO_SLIDES_ENABLED);
  const slidesVisibles = resolverSlidesCmsVisibles(slides, slidesCms, publicado, {
    image: IMAGES.heroHouse,
    eyebrow: 'MONOLITHE',
    title: 'Conoce nuestros proyectos inmobiliarios',
    text: 'Solicita información sobre nuestras propuestas y servicios.'
  }, promosHabilitadas);
  const [index, setIndex] = useState(0);
  const actual = index % slidesVisibles.length;

  useEffect(() => {
    const id = window.setInterval(() => setIndex((i) => (i + 1) % slidesVisibles.length), 7000);
    return () => window.clearInterval(id);
  }, [slidesVisibles.length]);

  const go = (dir: number) => setIndex((i) => (i + dir + slidesVisibles.length) % slidesVisibles.length);
  const slide = slidesVisibles[actual];

  return (
    <section className="relative isolate min-h-[560px] overflow-hidden bg-night lg:min-h-[680px]">
      {slidesVisibles.map((s, i) =>
        <img
          key={i}
          src={s.image}
          alt={i === actual ? s.title : ''}
          aria-hidden={i !== actual}
          className={cn(
            'absolute inset-0 h-full w-full object-cover transition-opacity duration-500 ease-out',
            i === actual ? 'opacity-100' : 'opacity-0'
          )} />

      )}
      <div
        className="absolute inset-0 bg-night/70"
        aria-hidden="true" />


      <div className="shell relative flex min-h-[560px] flex-col justify-center py-10 lg:py-16 lg:min-h-[680px]">
        <div className="grid items-center gap-9 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,0.85fr)] lg:gap-14">
        <div key={actual} className="max-w-2xl">
          <p className="inline-flex items-center gap-2 rounded-full border border-gold/40 bg-night/40 px-3.5 py-1.5 text-[12px] font-semibold uppercase tracking-[0.14em] text-gold-400">
            {slide.eyebrow}
          </p>
          <h1 className="mt-6 font-display text-[38px] leading-[1.08] text-white sm:text-5xl lg:text-[58px]">
            {slide.title}
          </h1>
          <p className="mt-5 max-w-xl text-[17px] leading-relaxed text-white/80">{slide.text}</p>

          <div className="mt-9 flex flex-col gap-3 sm:flex-row">
            <LinkButton to="/proyectos" size="lg">
              Conoce nuestros proyectos
            </LinkButton>
            <LinkButton
              to="/contacto"
              size="lg"
              variant="secondary"
              className="border-white/35 bg-transparent text-white hover:border-white hover:bg-white hover:text-night">

              Solicitar información
            </LinkButton>
          </div>
        </div>

        <div className="order-first w-full max-w-[480px] lg:order-none lg:justify-self-end"><LeadForm /></div>
        </div>
        <div className="mt-8 flex items-center gap-5">
          <div className="flex gap-2" role="tablist" aria-label="Diapositivas del hero">
            {slidesVisibles.map((s, i) =>
              <button
                key={i}
                role="tab"
                aria-selected={i === actual}
                aria-label={`Ir a la diapositiva ${i + 1}`}
                onClick={() => setIndex(i)}
                className={cn(
                  'h-1.5 rounded-full transition-[width,background-color] duration-200 ease-out',
                  i === actual ? 'w-10 bg-gold' : 'w-5 bg-white/35 hover:bg-white/60'
                )} />

            )}
          </div>
          <div className="flex gap-2">
            <button
              type="button"
              onClick={() => go(-1)}
              aria-label="Diapositiva anterior"
              className="flex h-10 w-10 items-center justify-center rounded-full border border-white/25 text-white transition-colors duration-150 ease-out hover:border-gold hover:text-gold">

              <ChevronLeftIcon className="h-4 w-4" />
            </button>
            <button
              type="button"
              onClick={() => go(1)}
              aria-label="Siguiente diapositiva"
              className="flex h-10 w-10 items-center justify-center rounded-full border border-white/25 text-white transition-colors duration-150 ease-out hover:border-gold hover:text-gold">

              <ChevronRightIcon className="h-4 w-4" />
            </button>
          </div>
        </div>
      </div>
    </section>);

}
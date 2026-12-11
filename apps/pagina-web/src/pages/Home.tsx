import {ArrowRightIcon,HeartHandshakeIcon,ShieldCheckIcon,MapIcon,SmartphoneIcon} from 'lucide-react';
import { useEffect, useState } from 'react';
import {useEditorial} from '../contexts/EditorialContext';
import { obtenerSomosInicio, type SomosInicio } from '../services/publicInstitutional';
import {HeroCarousel} from '../components/home/HeroCarousel';
import {FeaturedProject} from '../components/home/FeaturedProject';
import {LinkButton} from '../components/ui/Button';

const commitments=[
 {icon:MapIcon,title:'Proyectos con propósito',text:'Pensamos en espacios donde las familias puedan construir nuevos recuerdos y hacer realidad sus planes.'},
 {icon:ShieldCheckIcon,title:'Información que genera confianza',text:'Te orientamos sobre las características del terreno, las condiciones de adquisición y la documentación de tu compra.'},
 {icon:HeartHandshakeIcon,title:'Cerca de ti en cada etapa',text:'Desde tu primera consulta hasta la elección de tu lote, nuestro equipo comercial te acompaña de manera personalizada.'},
 {icon:SmartphoneIcon,title:'Una experiencia más conectada',text:'Consulta la disponibilidad de lotes, conoce nuestros proyectos y accede a nuestros canales digitales de atención.'}
];
export function Home(){
 const editorial=useEditorial();
 const [somos,setSomos]=useState<SomosInicio>({titulo:"Más que terrenos,",subtitulo:"construimos oportunidades.",contenido:"Somos una empresa inmobiliaria orientada a familias e inversionistas que buscan dar el siguiente paso hacia un patrimonio propio. Nuestra visión es acercarte a proyectos inmobiliarios mediante información clara, atención humana y herramientas que te permitan decidir con confianza."});
 useEffect(()=>{const c=new AbortController();obtenerSomosInicio(c.signal).then(v=>{if(!c.signal.aborted&&v)setSomos(v)}).catch(()=>{/* Conserva la presentación institucional existente si el CMS no responde. */});return()=>c.abort()},[]);
 return <><HeroCarousel/><FeaturedProject/>
 <section className="bg-bone py-14 lg:py-24">
  <div className="shell">
   <div className="overflow-hidden rounded-[32px] bg-[#102923] text-white">
    <div className="grid gap-7 p-7 sm:p-12 lg:grid-cols-[1fr_1fr] lg:items-center lg:p-16">
     <div><p className="text-xs font-bold uppercase tracking-[.2em] text-emerald-300">Somos MONOLITHE</p><h2 className="mt-4 font-display text-4xl leading-tight sm:text-5xl">{somos.titulo} <span className="text-emerald-300">{somos.subtitulo}</span></h2><p className="mt-6 max-w-xl text-[15px] leading-relaxed text-slate-200">{somos.contenido}</p><LinkButton to="/nosotros" variant="secondary" className="mt-7 border-white/30 bg-transparent text-white hover:bg-white hover:text-night">Conoce nuestra historia <ArrowRightIcon size={17}/></LinkButton></div>
     <div className="grid gap-3 sm:grid-cols-2">{commitments.map(({icon:Icon,title:originalTitle,text:originalText},i)=>{const copy=editorial['INICIO_VALOR_'+(i+1)];const title=copy?.titulo??originalTitle,text=copy?.contenido??originalText;return <article key={title} className="rounded-2xl border border-white/15 bg-white/5 p-5"><div className="flex h-11 w-11 items-center justify-center rounded-xl bg-emerald-300/10 text-emerald-300"><Icon size={23}/></div><h3 className="mt-4 font-semibold text-white">{title}</h3><p className="mt-2 text-sm leading-relaxed text-slate-300">{text}</p></article>})}</div>
    </div>
   </div>
  </div>
 </section></>;
}

import {ArrowRightIcon,EyeIcon,TargetIcon,ShieldCheckIcon,HeartHandshakeIcon,CompassIcon,SparklesIcon,MapPinIcon,FileCheckIcon,MaximizeIcon,RouteIcon,WalletIcon,CalendarDaysIcon,Building2Icon,TrendingUpIcon} from 'lucide-react';
import {LinkButton} from '../components/ui/Button';
import {IMAGES} from '../data/projects';
import {milestones,values} from '../data/site';
import {usePublicProjects} from '../contexts/PublicProjectsContext';
const guidance=[
 {icon:FileCheckIcon,title:'Documentación',text:'Consulta la situación registral de cada lote.'},
 {icon:MaximizeIcon,title:'Metrajes',text:'Conoce las áreas de los lotes disponibles.'},
 {icon:RouteIcon,title:'Ubicación',text:'Consulta la ruta y el tiempo de traslado.'},
 {icon:WalletIcon,title:'Condiciones comerciales',text:'Recibe información vigente sobre la adquisición.'}
];
const valueIcons=[ShieldCheckIcon,TargetIcon,HeartHandshakeIcon,SparklesIcon];
const valueColors=['bg-emerald-100 text-emerald-800','bg-amber-100 text-amber-800','bg-sky-100 text-sky-800','bg-violet-100 text-violet-800'];
const historyIcons=[Building2Icon,MapPinIcon,SparklesIcon,TrendingUpIcon];
export function About(){
 const {proyectos}=usePublicProjects();
 const losCocosVisible=proyectos.some(p=>p.codigo==='PROY-001');
 const history=milestones.filter(m=>losCocosVisible||m.year!=='Proyecto actual');
 return <>
  <section className="relative isolate overflow-hidden bg-night text-white">
   <img src={losCocosVisible?IMAGES.heroAvenue:IMAGES.team} alt="" aria-hidden="true" className="absolute inset-0 h-full w-full object-cover"/>
   <div className="absolute inset-0 bg-gradient-to-r from-[#091d19]/95 via-[#091d19]/85 to-[#091d19]/45"/>
   <div className="shell relative py-16 sm:py-24 lg:py-32">
    <p className="text-sm text-white/70"><a href="/" className="hover:text-white">Inicio</a> <span aria-hidden="true">/</span> Nosotros</p>
    <div className="mt-12 max-w-3xl"><p className="inline-flex items-center gap-2 rounded-full border border-emerald-200/40 bg-emerald-400/10 px-4 py-2 text-xs font-bold uppercase tracking-widest text-emerald-200"><span className="h-2 w-2 rounded-full bg-emerald-300"/> La esencia de MONOLITHE</p><h1 className="mt-5 font-display text-4xl leading-tight sm:text-5xl lg:text-6xl">Construimos relaciones <span className="text-emerald-300">basadas en confianza.</span></h1><p className="mt-5 max-w-xl text-base leading-relaxed text-white/85">MONOLITHE es una empresa inmobiliaria orientada al desarrollo y comercialización de proyectos que buscan ofrecer alternativas de vivienda e inversión.</p><LinkButton to="/proyectos" size="lg" className="mt-8">Conoce nuestros proyectos <ArrowRightIcon size={18}/></LinkButton></div>
   </div>
  </section>
  <section className="bg-white py-14 lg:py-24"><div className="shell grid items-center gap-10 lg:grid-cols-[1fr_1fr]">
   <div className="relative"><img src={IMAGES.team} alt="Atención inmobiliaria · imagen institucional referencial" className="aspect-[4/3] w-full rounded-[28px] object-cover shadow-lift" loading="lazy"/><div className="absolute bottom-4 left-4 right-4 rounded-2xl bg-[#102923]/95 p-5 text-white sm:right-auto sm:max-w-xs"><HeartHandshakeIcon className="text-emerald-300" size={26}/><p className="mt-2 font-display text-xl">Crecemos junto a ti</p><p className="mt-1 text-xs text-emerald-100">Cercanía, compromiso y confianza.</p></div></div>
   <div><p className="text-xs font-bold uppercase tracking-widest text-brand">Quiénes somos</p><h2 className="mt-3 font-display text-3xl leading-tight text-night sm:text-4xl">Una propuesta inmobiliaria que busca crecer junto a sus clientes</h2><p className="mt-5 text-[15px] leading-relaxed text-muted">MONOLITHE desarrolla su actividad inmobiliaria con el propósito de brindar información clara, atención cercana y alternativas de adquisición adaptadas a las necesidades de sus clientes.</p><p className="mt-4 text-[15px] leading-relaxed text-muted">{losCocosVisible?'Actualmente desarrollamos Los Cocos, ubicado en Picsi, Chiclayo. Nuestro proceso comercial comprende la orientación al cliente, coordinación de visitas, elección del lote y seguimiento durante la compra.':'Nuestro proceso comercial comprende orientación al cliente, coordinación de visitas, selección de alternativas inmobiliarias y seguimiento durante la compra.'}</p>
    <div className="mt-7 grid gap-3 sm:grid-cols-2">{guidance.map(({icon:Icon,title,text})=><div key={title} className="flex gap-3 rounded-2xl border border-line bg-bone p-4"><Icon className="shrink-0 text-brand" size={21}/><div><p className="text-sm font-bold text-night">{title}</p><p className="mt-1 text-xs leading-relaxed text-muted">{text}</p></div></div>)}</div>
   </div>
  </div></section>
  <section className="bg-bone py-14 lg:py-20"><div className="shell">
   <div className="max-w-2xl"><p className="text-xs font-bold uppercase tracking-widest text-brand">Nuestra historia</p><h2 className="mt-3 font-display text-3xl text-night sm:text-4xl">Una empresa en crecimiento</h2><p className="mt-4 text-[15px] leading-relaxed text-muted">Nuestra historia continúa construyéndose a medida que fortalecemos nuestros proyectos, procesos y relación con los clientes.</p></div>
   <ol className="mt-10 grid gap-5 md:grid-cols-2 lg:grid-cols-4">{history.map((m,i)=>{const Icon=historyIcons[milestones.indexOf(m)]??CalendarDaysIcon;return <li key={m.year} className="relative rounded-[22px] border border-line bg-white p-6 shadow-card"><div className="mb-5 flex items-center justify-between"><span className="flex h-12 w-12 items-center justify-center rounded-2xl bg-emerald-100 text-emerald-800"><Icon size={24}/></span><span className="font-display text-3xl text-gold-600">0{i+1}</span></div><p className="text-xs font-bold uppercase tracking-widest text-brand">{m.year}</p><h3 className="mt-2 font-display text-xl text-night">{m.title}</h3><p className="mt-3 text-sm leading-relaxed text-muted">{m.text}</p></li>})}</ol>
  </div></section>
  <section className="bg-white py-14 lg:py-20"><div className="shell">
   <div className="grid gap-5 lg:grid-cols-2">
    <article className="relative overflow-hidden rounded-[28px] bg-[#102923] p-7 text-white sm:p-10"><div className="absolute -right-10 -top-10 h-48 w-48 rounded-full border-[28px] border-white/5"/><TargetIcon size={34} className="text-emerald-300"/><p className="mt-6 text-xs font-bold uppercase tracking-widest text-emerald-300">Nuestro propósito</p><h2 className="mt-2 font-display text-3xl">Misión</h2><p className="mt-4 text-[15px] leading-relaxed text-emerald-50/90">Desarrollar y comercializar alternativas inmobiliarias mediante una atención cercana, información clara y procesos responsables, acompañando a nuestros clientes durante las diferentes etapas de su decisión de compra.</p></article>
    <article className="relative overflow-hidden rounded-[28px] bg-[#13283c] p-7 text-white sm:p-10"><div className="absolute -right-10 -top-10 h-48 w-48 rounded-full border-[28px] border-white/5"/><EyeIcon size={34} className="text-gold-400"/><p className="mt-6 text-xs font-bold uppercase tracking-widest text-gold-400">Hacia dónde vamos</p><h2 className="mt-2 font-display text-3xl">Visión</h2><p className="mt-4 text-[15px] leading-relaxed text-slate-100/90">Consolidarnos como una empresa inmobiliaria reconocida por la confianza de sus clientes, la mejora continua de sus procesos y el desarrollo responsable de sus proyectos.</p></article>
   </div>
   <div className="mt-16 text-center"><p className="text-xs font-bold uppercase tracking-widest text-brand">Nuestros valores</p><h2 className="mt-3 font-display text-3xl text-night sm:text-4xl">Principios que orientan nuestra forma de trabajar</h2><p className="mx-auto mt-4 max-w-2xl text-[15px] leading-relaxed text-muted">Estos principios representan la manera en que buscamos relacionarnos con nuestros clientes y desarrollar nuestros procesos.</p></div>
   <ul className="mt-8 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">{values.map((v,i)=>{const Icon=valueIcons[i]??CompassIcon;return <li key={v.title} className="rounded-2xl border border-line bg-white p-6 shadow-card"><span className={'flex h-12 w-12 items-center justify-center rounded-2xl '+valueColors[i%valueColors.length]}><Icon size={24}/></span><h3 className="mt-5 text-lg font-bold text-night">{v.title}</h3><p className="mt-3 text-sm leading-relaxed text-muted">{v.text}</p></li>})}</ul>
  </div></section>
  <section className="bg-bone py-12 lg:py-16"><div className="shell"><div className="relative overflow-hidden rounded-[28px] bg-[#102923] p-8 text-white lg:p-12"><div className="grid items-center gap-6 lg:grid-cols-[1fr_auto]"><div><p className="text-xs font-semibold uppercase tracking-widest text-emerald-300">Tu próximo paso</p><h2 className="mt-3 font-display text-3xl sm:text-4xl">{losCocosVisible?'¿Quieres conocer Los Cocos?':'¿Quieres conocer nuestros proyectos?'}</h2><p className="mt-4 max-w-xl text-sm leading-relaxed text-emerald-50/90">Podemos coordinar una visita al proyecto para que conozcas el terreno y recibas información sobre lotes, precios y alternativas de financiamiento.</p></div><div className="flex flex-wrap gap-3"><LinkButton to="/proyectos" size="lg">Ver proyectos</LinkButton><LinkButton to="/contacto" variant="secondary" size="lg" className="border-white/35 bg-transparent text-white hover:bg-white hover:text-night">Agendar una visita</LinkButton></div></div></div></div></section>
 </>;
}

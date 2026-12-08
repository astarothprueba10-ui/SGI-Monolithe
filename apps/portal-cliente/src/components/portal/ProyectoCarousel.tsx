import {useEffect,useState} from 'react';
import {ChevronLeftIcon,ChevronRightIcon,MapPinIcon,PauseIcon,PlayIcon} from 'lucide-react';
// Recursos referenciales publicados en pagina-web; el catálogo permite añadir futuros banners.
const banners=[
 {id:'cocos-plano',imagen:'/portal-proyectos/los-cocos-plano.jpg',titulo:'Condominio Campestre Los Cocos',detalle:'Picsi, Chiclayo · Lambayeque'},
 {id:'cocos-aerea',imagen:'/portal-proyectos/los-cocos-aerea.jpg',titulo:'Descubre Los Cocos',detalle:'Proyecto campestre de MONOLITHE'},
 {id:'cocos-parque',imagen:'/portal-proyectos/los-cocos-parque.jpg',titulo:'Espacios para disfrutar',detalle:'Condominio Campestre Los Cocos'}
];
export function ProyectoCarousel(){
 const [indice,setIndice]=useState(0),[fallidas,setFallidas]=useState<string[]>([]);
 const [pausado,setPausado]=useState(()=>window.matchMedia('(prefers-reduced-motion: reduce)').matches);
 const [interaccion,setInteraccion]=useState(0);
 useEffect(()=>{
  if(pausado||banners.length<2)return;
  const timer=window.setTimeout(()=>setIndice(i=>(i+1)%banners.length),10000);
  return()=>window.clearTimeout(timer);
 },[indice,pausado,interaccion]);
 const seleccionar=(i:number)=>{setIndice(i);setInteraccion(x=>x+1)};
 const b=banners[indice];
 const mover=(delta:number)=>{setIndice(i=>(i+delta+banners.length)%banners.length);setInteraccion(x=>x+1)};
 return <section aria-label="Proyectos y novedades de MONOLITHE" aria-roledescription="carrusel" className="relative isolate min-h-[232px] overflow-hidden rounded-card bg-ink-900 text-white shadow-card sm:min-h-[270px]">
  {!fallidas.includes(b.id)&&<img key={b.id} src={b.imagen} alt="" onError={()=>setFallidas(x=>[...x,b.id])} className="absolute inset-0 -z-20 h-full w-full object-cover"/>}
  <div className="absolute inset-0 -z-10 bg-gradient-to-r from-ink-900 via-ink-900/80 to-ink-900/20"/>
  <div className="flex min-h-[232px] max-w-xl flex-col justify-end px-5 pb-16 pt-8 sm:min-h-[270px] sm:px-9">
   <span className="w-fit rounded-full border border-brass-400/60 bg-ink-900/75 px-3 py-1 text-[11px] font-semibold uppercase tracking-widest text-brass-400">Nuestros proyectos</span>
   <h2 className="mt-3 text-xl font-bold leading-tight sm:text-3xl">{b.titulo}</h2><p className="mt-2 flex items-center gap-2 text-xs text-white/90 sm:text-sm"><MapPinIcon className="h-4 w-4 shrink-0 text-brass-400"/>{b.detalle}</p><p className="mt-3 text-[11px] text-white/80">Imagen referencial del proyecto</p>
  </div>
  <div className="absolute bottom-3 left-5 right-5 flex items-center justify-between gap-3">
   <div className="flex items-center gap-1.5">{banners.map((x,i)=><button key={x.id} type="button" aria-label={'Mostrar imagen '+(i+1)} aria-current={i===indice?'true':undefined} onClick={()=>seleccionar(i)} className="flex h-10 w-6 items-center sm:w-8 justify-center rounded-full focus-visible:ring-2 focus-visible:ring-brass-400"><span className={'h-2 rounded-full transition-all '+(i===indice?'w-6 bg-brass-400':'w-2 bg-white/70')}/></button>)}</div>
   <div className="flex gap-1 sm:gap-2"><button type="button" aria-label={pausado?"Reanudar carrusel":"Pausar carrusel"} onClick={()=>setPausado(p=>!p)} className="flex h-9 w-9 items-center justify-center rounded-full border border-white/30 bg-ink-900/70 hover:bg-ink-800 sm:h-10 sm:w-10">{pausado?<PlayIcon className="h-4 w-4"/>:<PauseIcon className="h-4 w-4"/>}</button><button type="button" aria-label="Imagen anterior" onClick={()=>mover(-1)} className="flex h-9 w-9 items-center justify-center rounded-full border sm:h-10 sm:w-10 border-white/30 bg-ink-900/70 hover:bg-ink-800"><ChevronLeftIcon className="h-5 w-5"/></button><button type="button" aria-label="Imagen siguiente" onClick={()=>mover(1)} className="flex h-9 w-9 items-center justify-center rounded-full border sm:h-10 sm:w-10 border-white/30 bg-ink-900/70 hover:bg-ink-800"><ChevronRightIcon className="h-5 w-5"/></button></div>
  </div>
 </section>;
}

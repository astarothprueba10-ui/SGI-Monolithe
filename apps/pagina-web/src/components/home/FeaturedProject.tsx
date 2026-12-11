import {useEffect,useState} from 'react';
import {ArrowLeftIcon,ArrowRightIcon,MapPinIcon,ImageIcon,CameraIcon} from 'lucide-react';
import {LinkButton} from '../ui/Button';
import {Modal} from '../ui/Primitives';
import {LeadForm} from '../public/LeadForm';
import {featuredProject,IMAGES} from '../../data/projects';
import {usePublicProjects} from '../../contexts/PublicProjectsContext';
import {urlImagenProyecto,obtenerPlanoPublico,type ImagenProyectoPublica,type InventarioPublico,type ProyectoDto} from '../../services/api';
import {useProjectMedia} from '../../hooks/useProjectMedia';
type Picture={src:string;title:string;detail:string};
const reference=(src:string,title:string):Picture=>({src,title,detail:'Imagen referencial'});
const galleryRefs=featuredProject.gallery.map((g,i)=>reference(g.src,['Plano general','Vista del entorno','Áreas verdes','Zona recreativa','Área deportiva','Pórtico de ingreso'][i]||g.caption));
const areaRefs=[reference(IMAGES.portico,'Pórtico de ingreso'),reference(IMAGES.parque,'Parques y áreas verdes'),reference(IMAGES.parrillas,'Zona de parrillas'),reference(IMAGES.cancha,'Áreas deportivas')];
const arrow='flex h-11 w-11 items-center justify-center rounded-full border border-current/20 hover:bg-black/10 focus-visible:outline focus-visible:outline-2 focus-visible:outline-emerald-500';
function Gallery({pictures}:{pictures:Picture[]}){
 const [index,setIndex]=useState(0);const i=index%Math.max(1,pictures.length);const p=pictures[i];
 if(!p)return <div className="flex aspect-[4/3] flex-col items-center justify-center gap-3 rounded-[28px] bg-bone p-6 text-center text-muted"><ImageIcon size={36}/>Fotografías pendientes de publicación</div>;
 return <div className="min-w-0"><div className="relative overflow-hidden rounded-[28px] bg-night shadow-lift">
 <img key={p.src} src={p.src} alt={p.title} loading="lazy" className="aspect-[4/3] w-full object-cover"/>
 <span className="absolute right-4 top-4 rounded-full bg-black/70 px-4 py-2 text-xs font-bold text-white">{i+1} / {pictures.length}</span>
 {pictures.length>1&&<>{[-1,1].map(d=><button key={d} type="button" aria-label={d<0?'Foto anterior':'Siguiente foto'} onClick={()=>setIndex(x=>(x+d+pictures.length)%pictures.length)} className={'absolute top-1/2 flex h-11 w-11 -translate-y-1/2 items-center justify-center rounded-full bg-black/70 text-white '+(d<0?'left-3':'right-3')}>{d<0?<ArrowLeftIcon/>:<ArrowRightIcon/>}</button>)}</>}
 <div className="absolute inset-x-4 bottom-4 rounded-2xl bg-black/70 p-4 text-white"><p className="flex items-center gap-2 font-semibold"><CameraIcon size={18}/>{p.title}</p><p className="mt-1 text-xs text-emerald-200">{p.detail}</p></div></div>
 <div className="mt-3 flex gap-3 overflow-x-auto pb-2">{pictures.map((p,j)=><button type="button" key={p.src+j} onClick={()=>setIndex(j)} aria-label={p.title} aria-current={i===j} className={'w-[23%] min-w-[80px] max-w-[145px] shrink-0 overflow-hidden rounded-xl border-2 '+(i===j?'border-emerald-500':'border-transparent opacity-75 hover:opacity-100')}><img src={p.src} alt="" loading="lazy" className="aspect-[4/3] w-full object-cover"/></button>)}</div></div>;
}
function Showcase({project:p}:{project:ProyectoDto}){
 const {items:media,managed}=useProjectMedia(p.idProyecto);
 const [inventory,setInventory]=useState<InventarioPublico|null>(null),[open,setOpen]=useState(false);
 const cocos=p.codigo==='PROY-001';const name=p.nombreComercial||p.nombre;
 useEffect(()=>{const c=new AbortController();obtenerPlanoPublico(p.idProyecto,c.signal).then(v=>{if(!c.signal.aborted)setInventory(v)}).catch(()=>{});return()=>c.abort()},[p.idProyecto]);
 const convert=(m:ImagenProyectoPublica):Picture=>({src:urlImagenProyecto(p.idProyecto,m.id),title:m.titulo,detail:(m.tipo==='FOTO'?'Fotografía del proyecto':'Proyección 3D · Referencial')+(m.detalle?' · '+m.detalle:'')});
 const g=(media??[]).filter(m=>m.categoria==='GALERIA').map(convert),a=(media??[]).filter(m=>m.categoria==='AREA').map(convert);
 const pictures=g.length?g:cocos&&managed&&!managed.includes('GALERIA')?galleryRefs:[],areas=a.length?a:cocos&&managed&&!managed.includes('AREA')?areaRefs:[];
 const available=inventory?.lotes.filter(l=>l.estado==='DISPONIBLE');const fmt=(v:number)=>new Intl.NumberFormat('es-PE',{maximumFractionDigits:2}).format(v);
 const specs=[p.areaTotal!=null?['Área total',fmt(p.areaTotal)+' m²']:null,inventory?['Lotes disponibles',String(available?.length??0)+' de '+inventory.lotes.length]:null,available?.length?['Lotes desde',fmt(Math.min(...available.map(l=>l.areaM2)))+' m²']:null].filter((x):x is string[]=>x!==null);
 return <><div className="grid items-center gap-9 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
 <Gallery key={pictures.map(x=>x.src).join('|')} pictures={pictures}/>
 <div><p className="text-xs font-bold uppercase tracking-widest text-brand">{cocos?'Vive la experiencia campestre':'Nuestros proyectos'}</p><h3 className="mt-3 font-display text-4xl leading-tight text-night sm:text-5xl">{name}</h3><p className="mt-4 flex items-center gap-2 text-sm text-muted"><MapPinIcon size={18} className="text-brand"/>{[p.distrito,p.provincia,p.departamento].filter(Boolean).join(', ')}</p><p className="mt-5 whitespace-pre-line text-[15px] leading-relaxed text-muted">{p.descripcionComercial||p.resumenComercial||p.descripcion||(cocos?featuredProject.description:'Conoce las características del proyecto.')}</p>
 <div className="mt-6 grid grid-cols-2 gap-3">{specs.map(([label,value])=><div key={label} className="rounded-2xl border border-line bg-bone p-4"><p className="text-xs text-muted">{label}</p><p className="mt-1 text-lg font-bold text-night">{value}</p></div>)}</div>
 <div className="mt-7 flex flex-wrap gap-3"><LinkButton to={'/proyectos/'+p.codigo.toLowerCase()} size="lg">Explorar proyecto <ArrowRightIcon size={17}/></LinkButton><button type="button" onClick={()=>setOpen(true)} className="rounded-xl border border-line px-5 py-3 text-sm font-semibold text-night hover:bg-bone">Solicitar información</button></div></div></div>
 <Modal open={open} onClose={()=>setOpen(false)} title={'Información · '+name} size="sm"><LeadForm compact idProyecto={p.idProyecto}/></Modal>
 <div className="mt-14 rounded-[30px] bg-[#111e24] p-5 text-white sm:p-8 lg:p-10"><p className="text-xs font-bold uppercase tracking-widest text-emerald-300">Espacios para compartir</p><h3 className="mt-3 font-display text-3xl sm:text-4xl">Áreas a <span className="text-emerald-300">disfrutar</span></h3><p className="mt-3 text-sm text-slate-300">{name} · Conoce sus espacios y propuestas recreativas.</p>{areas.length?<div className="mt-7 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">{areas.map((p,i)=><figure key={p.src+i} className="relative overflow-hidden rounded-[22px] bg-[#25363a]"><img src={p.src} alt={p.title} loading="lazy" className="aspect-[4/3] w-full object-cover"/><figcaption className="absolute inset-x-3 bottom-3 rounded-xl bg-black/75 p-3"><p className="font-semibold">{p.title}</p><p className="mt-1 text-xs text-emerald-300">{p.detail}</p></figcaption></figure>)}</div>:<p className="mt-6 text-sm text-slate-300">Fotografías de áreas comunes pendientes de publicación.</p>}</div></>;
}
export function FeaturedProject(){
 const {proyectos,cargando,error,reintentar}=usePublicProjects();const ordered=[...proyectos].sort((a,b)=>Number(b.codigo==='PROY-001')-Number(a.codigo==='PROY-001')||Number(Boolean(b.destacado))-Number(Boolean(a.destacado))||(a.orden??9999)-(b.orden??9999)||a.codigo.localeCompare(b.codigo));
 const [index,setIndex]=useState(0);const i=index%Math.max(1,ordered.length),p=ordered[i];
 if(!p)return cargando?<p className="shell py-10 text-muted">Cargando proyectos…</p>:error?<section className="shell py-12 text-center"><p className="text-muted">No pudimos consultar los proyectos.</p><button type="button" className="mt-4 rounded-xl bg-brand px-5 py-3 text-sm font-semibold text-white" onClick={reintentar}>Reintentar</button></section>:null;
 return <section id="nuestros-proyectos" className="bg-white py-14 lg:py-20"><div className="shell"><div className="mb-8 flex flex-wrap items-end justify-between gap-4"><div><p className="text-sm font-semibold text-brand">Nuestros proyectos</p><h2 className="mt-2 font-display text-3xl text-night sm:text-4xl">Encuentra un lugar para tu futuro</h2></div>{ordered.length>1&&<div className="flex items-center gap-3 text-night"><button type="button" className={arrow} aria-label="Proyecto anterior" onClick={()=>setIndex(x=>(x-1+ordered.length)%ordered.length)}><ArrowLeftIcon size={21}/></button><span className="text-sm font-semibold">{i+1} / {ordered.length}</span><button type="button" className={arrow} aria-label="Siguiente proyecto" onClick={()=>setIndex(x=>(x+1)%ordered.length)}><ArrowRightIcon size={21}/></button></div>}</div>
 {ordered.length>1&&<div className="mb-6 flex flex-wrap gap-2">{ordered.map((item,j)=><button type="button" key={item.idProyecto} aria-current={i===j} onClick={()=>setIndex(j)} className={'rounded-full border px-4 py-2 text-xs font-semibold '+(i===j?'border-night bg-night text-white':'border-line text-night hover:bg-bone')}>{item.nombreComercial||item.nombre}</button>)}</div>}<Showcase key={p.idProyecto} project={p}/></div></section>;
}

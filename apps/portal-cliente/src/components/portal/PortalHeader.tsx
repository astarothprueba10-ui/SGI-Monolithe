import {PortalNotificationsBell} from './PortalNotificationsBell';
import {useEffect,useMemo,useRef,useState} from 'react';
import {Link,useLocation,useNavigate} from 'react-router-dom';
import {ChevronDownIcon,ChevronRightIcon,LogOutIcon,MenuIcon,SearchIcon,UserRoundIcon,HeadphonesIcon,ShieldCheckIcon} from 'lucide-react';
import {clearPortalSession,getPortalRefreshToken,getPortalVisualIdentity} from '../../lib/portalSession';
import {authApi} from '../../lib/apiClient';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {navItems} from './PortalSidebar';
import {rutaMiLote} from '../../utils/seleccionLote';
import type {PortalResumenReal} from '../../types/portal-resumen';
import type {PortalVouchersResponse} from '../../types/portal-vouchers';
import type {PortalDocumentosResponse} from '../../types/portal-documentos-alertas';

type Resultado={id:string;titulo:string;detalle:string;to:string;busqueda:string};
const normalizar=(v:string)=>v.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim();
const modulos:Resultado[]=[
 ...navItems.map(n=>({id:n.to,titulo:n.label,detalle:'Módulo del portal',to:n.to,busqueda:n.label})),
 {id:'perfil',titulo:'Mi perfil',detalle:'Cuenta del cliente',to:'/portal/perfil',busqueda:'perfil cuenta datos personales'}
];
export function PortalHeader({onOpenMenu,menuOpen}:{onOpenMenu:()=>void;menuOpen:boolean}) {
 const navigate=useNavigate(),location=useLocation();
 const [query,setQuery]=useState(''),[buscar,setBuscar]=useState(false),[perfil,setPerfil]=useState(false);
 const [datos,setDatos]=useState<Resultado[]>([]),[cargando,setCargando]=useState(false),[parcial,setParcial]=useState(false);
 const [saliendo,setSaliendo]=useState(false);
 const searchRoot=useRef<HTMLDivElement>(null),profileRoot=useRef<HTMLDivElement>(null),input=useRef<HTMLInputElement>(null);
 const {nombreMostrar,iniciales}=getPortalVisualIdentity();
 const seccion=modulos.find(n=>n.to===location.pathname)?.titulo??'Portal';
 useEffect(()=>{setBuscar(false);setPerfil(false);setQuery('');setDatos([])},[location.pathname,location.search]);
 useEffect(()=>{
  const afuera=(e:PointerEvent)=>{if(!searchRoot.current?.contains(e.target as Node))setBuscar(false);if(!profileRoot.current?.contains(e.target as Node))setPerfil(false)};
  const teclas=(e:KeyboardEvent)=>{if(e.key==='Escape'){setBuscar(false);setPerfil(false)}if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='k'){e.preventDefault();input.current?.focus();setBuscar(true)}};
  document.addEventListener('pointerdown',afuera);document.addEventListener('keydown',teclas);
  return()=>{document.removeEventListener('pointerdown',afuera);document.removeEventListener('keydown',teclas)};
 },[]);
 useEffect(()=>{
  if(!buscar||query.trim().length<2){setCargando(false);return}
  const abort=new AbortController();
  setCargando(true);setParcial(false);
  const timer=window.setTimeout(async()=>{
   const [res,vou,doc]=await Promise.allSettled([
    portalCoreGet<PortalResumenReal>('/portal-cliente/resumen',abort.signal),
    portalCoreGet<PortalVouchersResponse>('/portal-cliente/vouchers',abort.signal),
    portalCoreGet<PortalDocumentosResponse>('/portal-cliente/documentos',abort.signal)
   ]);
   if(abort.signal.aborted)return;
   const items:Resultado[]=[];
   if(res.status==='fulfilled')for(const o of res.value.operaciones){
    const titulo=o.proyecto+' · '+o.codigo_lote;
    items.push({id:'venta-'+o.id_venta,titulo,detalle:o.codigo_venta+' · Mi lote',to:rutaMiLote(o.id_venta),busqueda:[titulo,o.codigo_venta,o.numero_lote,o.manzana??''].join(' ')});
    if(o.financiamiento)items.push({id:'plan-'+o.id_venta,titulo:'Cronograma · '+o.codigo_lote,detalle:o.codigo_venta,to:'/portal/cronograma',busqueda:[titulo,o.codigo_venta,'cronograma cuotas financiamiento',o.financiamiento.codigoPlan].join(' ')});
   }
   if(vou.status==='fulfilled')for(const v of vou.value.comprobantes)items.push({id:'voucher-'+v.idVoucher,titulo:v.codigoVoucher,detalle:v.codigoVenta+' · '+v.estadoVoucher,to:'/portal/pagos',busqueda:[v.codigoVoucher,v.codigoVenta,v.numeroOperacion??'',v.nombreArchivo,'pago voucher comprobante'].join(' ')});
   if(doc.status==='fulfilled')for(const d of doc.value.items)items.push({id:'doc-'+d.tipo+'-'+d.idDocumento,titulo:d.nombre,detalle:d.codigoVenta+' · '+d.codigoContrato,to:'/portal/documentos',busqueda:[d.nombre,d.codigoVenta,d.codigoContrato,d.nombreArchivo,d.categoria].join(' ')});
   setDatos(items);setParcial([res,vou,doc].some(x=>x.status==='rejected'));setCargando(false);
  },300);
  return()=>{abort.abort();window.clearTimeout(timer)};
 },[buscar,query]);
 const resultados=useMemo(()=>{const q=normalizar(query);return q.length<2?[]:[...modulos,...datos].filter(x=>normalizar(x.busqueda).includes(q)).slice(0,12)},[query,datos]);
 const ir=(r:Resultado)=>{setQuery('');setBuscar(false);navigate(r.to)};
 const salir=async()=>{
  if(saliendo)return;setSaliendo(true);const refreshToken=getPortalRefreshToken();
  try{if(refreshToken)await authApi.post<void>('/logout',{refreshToken})}
  catch{/* La limpieza local se realiza aunque falle la revocación remota. */}
  finally{clearPortalSession();navigate('/login',{replace:true});setSaliendo(false)}
 };
 return <header className="sticky top-0 z-30 flex shrink-0 flex-wrap items-center gap-2 border-b border-slateux-200 bg-white px-3 py-2.5 sm:px-5 lg:flex-nowrap lg:gap-4">
  <button type="button" onClick={onOpenMenu} aria-label="Abrir navegación" aria-expanded={menuOpen} aria-controls="portal-mobile-navigation" className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-md border border-slateux-200 text-ink-700 lg:hidden"><MenuIcon className="h-5 w-5"/></button>
  <nav aria-label="Migaja de pan" className="flex min-w-0 flex-1 items-center gap-1.5 text-xs text-slateux-600 lg:flex-none">
   <Link to="/portal" className="shrink-0 font-medium text-ink-700 hover:underline">Portal</Link><ChevronRightIcon className="h-3 w-3 shrink-0 text-brass-500"/><span aria-current="page" className="truncate font-semibold text-ink-800">{seccion}</span>
  </nav>
  <div ref={searchRoot} className="relative order-last w-full min-w-0 lg:order-none lg:ml-auto lg:w-auto lg:flex-1 lg:max-w-xl">
   <SearchIcon className="pointer-events-none absolute left-3 top-3 h-4 w-4 text-slateux-400"/>
   <input ref={input} type="search" aria-label="Buscador global del portal" placeholder="Buscar lote, pago, documento…" value={query} onFocus={()=>setBuscar(true)} onChange={e=>{setQuery(e.target.value);setBuscar(true)}} onKeyDown={e=>{if(e.key==='Enter'&&resultados[0]){e.preventDefault();ir(resultados[0])}}} className="h-10 w-full rounded-md border border-slateux-200 bg-slateux-50 pl-9 pr-3 text-sm text-ink-800 placeholder:text-slateux-500 focus:border-ink-600 focus:bg-white focus:outline-none focus:ring-2 focus:ring-brass-400/40 md:pr-16"/>
   <kbd className="pointer-events-none absolute right-3 top-2.5 hidden rounded border border-slateux-200 bg-white px-1.5 text-xs text-slateux-500 md:block">Ctrl K</kbd>
   {buscar&&query.trim().length>=2&&<section aria-label="Resultados de búsqueda" className="fixed left-3 right-3 top-[7rem] z-50 max-h-[65vh] overflow-y-auto rounded-lg border border-slateux-200 bg-white py-2 shadow-xl sm:absolute sm:left-0 sm:right-0 sm:top-12">
    <p className="px-3 py-1 text-xs font-semibold text-slateux-500">Tus módulos y operaciones</p>
    {resultados.map(r=><button key={r.id} type="button" onClick={()=>ir(r)} className="flex w-full flex-col gap-1 px-3 py-2.5 text-left hover:bg-slateux-50 focus-visible:bg-brass-50"><span className="break-words text-sm font-semibold text-ink-800">{r.titulo}</span><span className="text-xs text-slateux-600">{r.detalle}</span></button>)}
    {cargando&&<p role="status" className="px-3 py-2 text-xs text-slateux-500">Buscando en tus operaciones…</p>}
    {!cargando&&resultados.length===0&&<p className="px-3 py-3 text-sm text-slateux-600">Sin coincidencias.</p>}
    {!cargando&&parcial&&<p role="status" className="px-3 py-2 text-xs text-warn-700">Algunos datos no están disponibles. Prueba nuevamente.</p>}
   </section>}
  </div>
  <PortalNotificationsBell/>
  <div ref={profileRoot} className="relative shrink-0">
   <button type="button" aria-label="Menú de cuenta" aria-expanded={perfil} onClick={()=>setPerfil(x=>!x)} className="flex items-center gap-2 rounded-md px-1.5 py-1.5 text-ink-800 hover:bg-slateux-50 focus-visible:ring-2 focus-visible:ring-brass-400">
    <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-ink-800 text-xs font-semibold text-white">{iniciales}</span><span className="hidden max-w-36 text-left sm:block"><span className="block truncate text-sm font-semibold">{nombreMostrar}</span><span className="block text-xs text-slateux-500">Cliente</span></span><ChevronDownIcon className="h-4 w-4 text-slateux-500"/>
   </button>
   {perfil&&<section aria-label="Cuenta" className="absolute right-0 top-full z-50 mt-2 w-[min(18rem,calc(100vw-1.5rem))] overflow-hidden rounded-lg border border-slateux-200 bg-white shadow-xl">
    <div className="border-b border-slateux-200 px-4 py-3"><p className="break-words font-semibold text-ink-800">{nombreMostrar}</p><span className="mt-2 inline-flex rounded border border-slateux-200 bg-slateux-50 px-2 py-1 text-xs font-medium text-ink-700">CLIENTE</span></div>
    <Link to="/portal/perfil" onClick={()=>setPerfil(false)} className="flex items-center gap-3 px-4 py-3 text-sm text-ink-700 hover:bg-slateux-50"><UserRoundIcon className="h-4 w-4"/>Mi perfil</Link>
    <Link to="/portal/soporte" onClick={()=>setPerfil(false)} className="flex items-center gap-3 px-4 py-3 text-sm text-ink-700 hover:bg-slateux-50"><HeadphonesIcon className="h-4 w-4"/>Soporte</Link>
    <div className="flex items-center gap-3 border-t border-slateux-100 px-4 py-3 text-xs text-slateux-600"><ShieldCheckIcon className="h-4 w-4 text-success-700"/>Acceso a tus operaciones</div>
    <button type="button" disabled={saliendo} onClick={()=>void salir()} className="flex w-full items-center gap-3 border-t border-slateux-200 px-4 py-3 text-left text-sm font-medium text-danger-700 hover:bg-danger-50 disabled:opacity-50"><LogOutIcon className="h-4 w-4"/>{saliendo?'Cerrando…':'Cerrar sesión'}</button>
   </section>}
  </div>
 </header>;
}

import {destinoReintentoSeguro,rechazosAccionables} from '../../utils/estadoFinancieroPrepago';
import {useEffect,useRef,useState} from 'react';
import {Link,useNavigate,useLocation} from 'react-router-dom';
import {Hourglass,CheckCircle2, XCircle,ReceiptTextIcon,Info, X,Eye,CalendarDays,FileText,ArrowRight,LandPlotIcon,LayersIcon} from 'lucide-react';
import {PageHeader} from '../../components/portal/PageHeader';
import {SelectorNuevoPago} from '../../components/portal/SelectorNuevoPago';
import {Button} from '../../components/ui/Button';
import {Card,CardHeader} from '../../components/ui/Card';
import {portalCoreGet,portalCorePost} from '../../lib/portalCoreApi';
import {supabase} from '../../lib/supabase';
import {crearDeclaracionEfectivo} from '../../utils/declaracionEfectivo';
import {ApiError} from '../../lib/apiClient';
import {getPortalSessionUser} from '../../lib/portalSession';
import {leerAlertas,marcarAlertas,claveRechazo,eventoLecturas} from '../../lib/alertasLeidas';
import type {DestinoVoucher,PortalVoucher,PortalVouchersResponse,ResumenPagoRecibido,PortalAmortizacionHistorial,PortalCuentaReceptora,PortalCargaVoucher} from '../../types/portal-vouchers';
import {ModalPagoRecibido} from '../../components/portal/ModalPagoRecibido';
import {formatCurrency,formatDate} from '../../utils/format';
import type {PortalLotesContratosResponse} from '../../types/portal-lotes-contratos';

const tonos:Record<PortalVoucher['estadoVoucher'],string>={PENDIENTE:'bg-warn-50 text-warn-700',APROBADO:'bg-success-50 text-success-700',RECHAZADO:'bg-danger-50 text-danger-700'};
const etiquetas:Record<PortalVoucher['estadoVoucher'],string>={PENDIENTE:'En revisión',APROBADO:'Aprobado',RECHAZADO:'Rechazado'};
const concepto=(v:PortalVoucher)=>v.destino==='PREPAGO'?'Amortización anticipada':v.destino==='INICIAL'?'Inicial adicional':'Pago de cuota '+(v.numeroCuota??'');
const nombreComprobante=(v:PortalVoucher)=>/^DECLARACION-EFECTIVO-PENDIENTE-.*\.pdf$/i.test(v.nombreArchivo)?'Declaración de efectivo.pdf':v.nombreArchivo;
type Filtro='TODOS'|PortalVoucher['estadoVoucher']|'OBSERVADA'|'RECTIFICADA'|'SUBSANADA';
const estadoAmortizacion=(a:PortalAmortizacionHistorial):Exclude<Filtro,'TODOS'>=>a.estado==='APLICADA'?'APROBADO':a.estado==='RECHAZADA'?'RECHAZADO':a.estado==='OBSERVADA'?'OBSERVADA':a.estado==='RECTIFICADA'?'RECTIFICADA':'PENDIENTE';
const modalidadAmortizacion=(a:PortalAmortizacionHistorial)=>a.modalidad==='LIQUIDACION_TOTAL'?'Liquidación anticipada':a.modalidad==='REDUCIR_CUOTA'?'Amortización · Reducir cuota':'Amortización · Reducir plazo';
export function Pagos(){
 const navigate=useNavigate(),location=useLocation(),usuario=getPortalSessionUser()?.idUsuario;
 const formulario=useRef<HTMLDivElement>(null),historial=useRef<HTMLElement>(null),enlaceProcesado=useRef('');
 const [bloqueado,setBloqueado]=useState(false),[intento,setIntento]=useState(0),[registrando,setRegistrando]=useState(false);
 const [recibido,setRecibido]=useState<ResumenPagoRecibido|null>(null),[inicioCuota,setInicioCuota]=useState<number|undefined>();
 const [irAlHistorial,setIrAlHistorial]=useState(false);
 useEffect(()=>{if(irAlHistorial&&!registrando){historial.current?.scrollIntoView({behavior:'smooth',block:'start'});setIrAlHistorial(false);}},[irAlHistorial,registrando]);
 const [reintento,setReintento]=useState<{idVenta:number;destino:DestinoVoucher;idCuota:number|null;motivo:string}|undefined>();
 const [datos,setDatos]=useState<PortalVouchersResponse|null>(null),[error,setError]=useState<string|null>(null),[cargando,setCargando]=useState(true),[version,setVersion]=useState(0);
 const [venta,setVenta]=useState('TODAS'),[filtro,setFiltro]=useState<Filtro>('TODOS'),[detalle,setDetalle]=useState<number|null>(null);
 const [detalleAmortizacion,setDetalleAmortizacion]=useState<string|null>(null);
 const [compras,setCompras]=useState<PortalLotesContratosResponse|null>(null),[errorCompras,setErrorCompras]=useState(false);
 useEffect(()=>{const abort=new AbortController();setErrorCompras(false);
  void portalCoreGet<PortalLotesContratosResponse>('/portal-cliente/lotes-contratos',abort.signal).then(r=>{if(!abort.signal.aborted)setCompras(r)}).catch(()=>{if(!abort.signal.aborted)setErrorCompras(true)});
  return()=>abort.abort();
 },[version]);
 const [leidas,setLeidas]=useState<string[]>(()=>usuario?leerAlertas(usuario):[]);
 useEffect(()=>{const sync=()=>setLeidas(usuario?leerAlertas(usuario):[]);sync();window.addEventListener(eventoLecturas,sync);window.addEventListener('storage',sync);return()=>{window.removeEventListener(eventoLecturas,sync);window.removeEventListener('storage',sync)}},[usuario]);
 useEffect(()=>{
 const controller=new AbortController();let enCurso=false;
 const actualizar=async(inicial=false)=>{if(enCurso||controller.signal.aborted||(!inicial&&document.visibilityState==='hidden'))return;enCurso=true;if(inicial)setCargando(true);
 try{const r=await portalCoreGet<PortalVouchersResponse>('/portal-cliente/vouchers',controller.signal);if(!controller.signal.aborted){setDatos(r);setError(null);}}
 catch(e){if(controller.signal.aborted)return;if(e instanceof ApiError&&e.status===401){navigate('/login',{replace:true});return;}setError(e instanceof Error?e.message:'No se pudieron consultar los comprobantes.');}
 finally{enCurso=false;if(!controller.signal.aborted)setCargando(false);}};
 void actualizar(true);const timer=window.setInterval(()=>{if(!bloqueado)void actualizar()},30000);return()=>{controller.abort();window.clearInterval(timer)};
 },[navigate,version,bloqueado]);
 const comprobantes=datos?.comprobantes??[];
 const amortizaciones=datos?.amortizaciones??[];
 const idsAplicados=new Set(amortizaciones.filter(a=>a.idVoucher!=null).map(a=>a.idVoucher));
 const historialUnificado=[...comprobantes.filter(v=>!idsAplicados.has(v.idVoucher)).map(v=>({tipo:'voucher' as const,v,fecha:v.fechaRegistro,idVenta:v.idVenta,estado:v.observacionPendiente?'OBSERVADA' as const:v.estadoVoucher==='PENDIENTE'&&v.subsanado?'SUBSANADA' as const:v.estadoVoucher})),
 ...amortizaciones.map(a=>({tipo:'amortizacion' as const,a,fecha:a.fechaRegistro,idVenta:a.idVenta,estado:estadoAmortizacion(a)}))].sort((a,b)=>b.fecha.localeCompare(a.fecha));
 const opcionesCompra=new Map<string,string>();
 for(const o of datos?.operaciones??[])opcionesCompra.set(String(o.idVenta),(o.manzana??'Manzana sin registrar')+' · Lote '+o.numeroLote);
 for(const o of compras?.items??[])opcionesCompra.set(String(o.idVenta),(o.lote.codigoManzana??o.lote.manzana??'Manzana sin registrar')+' · Lote '+o.lote.numero);
 for(const c of historialUnificado)if(!opcionesCompra.has(String(c.idVenta)))opcionesCompra.set(String(c.idVenta),c.tipo==='voucher'?c.v.codigoVenta:c.a.codigoVenta);
 const elegirCompra=(id:string)=>{setVenta(id);setDetalle(null);setDetalleAmortizacion(null);};
 const porCompra=historialUnificado.filter(v=>venta==='TODAS'||String(v.idVenta)===venta);
 const visibles=porCompra.filter(v=>filtro==='TODOS'||v.estado===filtro||(filtro==='PENDIENTE'&&v.estado==='SUBSANADA')||(filtro==='SUBSANADA'&&v.tipo==='voucher'&&!!v.v.subsanado));
 const accionables=rechazosAccionables(comprobantes,datos?.operaciones??[]);
 const alertas=accionables.filter(v=>!leidas.includes(claveRechazo(v.idVoucher)));
 const marcar=(vs:PortalVoucher[])=>{if(usuario)setLeidas(marcarAlertas(usuario,vs.map(v=>claveRechazo(v.idVoucher))))};
 const destinoReintento=(v:PortalVoucher)=>accionables.some(x=>x.idVoucher===v.idVoucher)?destinoReintentoSeguro(v,datos?.operaciones??[]):undefined;
 const abrirReintento=(v:PortalVoucher)=>{const d=destinoReintento(v);if(!d||bloqueado)return;marcar([v]);setReintento(d);setIntento(n=>n+1);formulario.current?.scrollIntoView({behavior:'smooth',block:'start'});};
 const verDetalle=(v:PortalVoucher)=>{setDetalle(d=>d===v.idVoucher?null:v.idVoucher);if(v.estadoVoucher==='RECHAZADO')marcar([v]);};
 useEffect(()=>{const id=new URLSearchParams(location.search).get('reintento');if(!id||!datos||bloqueado||enlaceProcesado.current===location.search)return;
 const v=datos.comprobantes.find(c=>String(c.idVoucher)===id);if(v){enlaceProcesado.current=location.search;setVenta('TODAS');setFiltro(v.observacionPendiente?'OBSERVADA':v.estadoVoucher==='PENDIENTE'&&v.subsanado?'SUBSANADA':v.estadoVoucher);setDetalle(v.idVoucher);marcar([v]);historial.current?.scrollIntoView({behavior:'smooth'});}
 },[location.search,datos,bloqueado]);
 const enRevision=historialUnificado.filter(c=>c.estado==='PENDIENTE'||c.estado==='SUBSANADA').length,aprobados=historialUnificado.filter(c=>c.estado==='APROBADO').length,rechazados=historialUnificado.filter(c=>c.estado==='RECHAZADO').length;
 const tarjetas=[{t:'En revisión',n:enRevision,d:'Comprobantes en análisis',Icon:Hourglass,cl:'bg-warn-50 text-warn-700',f:'PENDIENTE'},{t:'Aprobados',n:aprobados,d:'Comprobantes aprobados',Icon:CheckCircle2,cl:'bg-success-50 text-success-700',f:'APROBADO'},{t:'Rechazados',n:rechazados,d:accionables.length+' requieren atención',Icon:XCircle,cl:'bg-danger-50 text-danger-700',f:'RECHAZADO'}] as const;
 const irHistorial=(f:Filtro)=>{setVenta('TODAS');setDetalle(null);setDetalleAmortizacion(null);setFiltro(f);historial.current?.scrollIntoView({behavior:'smooth',block:'start'});};
 return <div className="space-y-5">
 <PageHeader eyebrow="Pagos y vouchers" title="Pagos y vouchers" description="Registra un pago y consulta el estado de tus comprobantes."/>
 {cargando&&!datos&&<Card className="p-5"><p role="status" className="text-sm">Consultando tus pagos…</p></Card>}
 {error&&<Card className="p-4"><p role="alert" className="text-sm text-danger-700">{error}</p><Button size="sm" variant="secondary" disabled={bloqueado} onClick={()=>setVersion(v=>v+1)}>Reintentar</Button></Card>}
 {datos&&<>
 {!registrando&&<><div className="grid gap-3 sm:grid-cols-3">{tarjetas.map(({t,n,d,Icon,cl,f})=><button type="button" key={t} onClick={()=>irHistorial(f)} className="relative flex items-center gap-4 overflow-hidden rounded-xl border border-slateux-200 bg-white p-4 text-left shadow-sm transition hover:shadow-md focus-visible:ring-2 focus-visible:ring-brass-400"><span className={'absolute -right-8 -bottom-16 h-40 w-40 rotate-45 rounded-3xl opacity-40 '+cl}/><span className={'relative rounded-xl p-3 '+cl}><Icon className="h-6 w-6"/></span><span className="relative"><span className="block text-sm font-semibold text-ink-800">{t}</span><span className="block text-2xl font-bold tabular-nums text-ink-800">{n}</span><span className="block text-xs text-slateux-600">{d}</span></span></button>)}</div>
 {alertas.length>0&&<div className="flex flex-wrap items-center gap-3 rounded-xl border border-brass-200 bg-brass-50/60 px-4 py-3"><Info className="h-5 w-5 shrink-0 text-brass-600"/><p className="flex-1 text-sm text-ink-800">Tienes {alertas.length} {alertas.length===1?'comprobante rechazado':'comprobantes rechazados'} por revisar.</p><button type="button" className="text-xs font-semibold underline" onClick={()=>{irHistorial('RECHAZADO');setDetalle(alertas[0].idVoucher);marcar([alertas[0]]);}}>Ver detalles</button><button type="button" aria-label="Cerrar aviso" onClick={()=>marcar(alertas)}><X className="h-4 w-4 text-slateux-600"/></button></div>}
 </>}
 <div ref={formulario} className="space-y-2">{reintento&&<Button size="sm" variant="secondary" disabled={bloqueado} onClick={()=>{setReintento(undefined);setIntento(n=>n+1)}}>Volver a elegir tipo de pago</Button>}
 <SelectorNuevoPago inicioCuota={inicioCuota} onPagoRecibido={setRecibido} cuentas={datos.cuentas??[]} onPasoCambio={setRegistrando} key={intento} operaciones={datos.operaciones} metodos={datos.metodos} reintento={reintento} onBloqueoCambio={setBloqueado} actualizando={cargando||!!error} onRegistrado={()=>setVersion(v=>v+1)}/></div>
 {!registrando&&<section ref={historial} aria-label="Historial de pagos" className="scroll-mt-4"><Card as="section"><CardHeader title="Historial de pagos" description="Consulta todos tus pagos y el estado de tus comprobantes." icon={<ReceiptTextIcon className="h-5 w-5 text-brass-600"/>}
 />
 <div className="space-y-2 border-b border-slateux-100 px-4 py-4">
  <p className="text-xs font-semibold text-ink-700">Selecciona tu lote</p>
  <div role="group" aria-label="Filtrar historial por compra" className="grid gap-2 sm:flex sm:flex-wrap">
   {[{id:'TODAS',label:'Todas mis compras',Icon:LayersIcon},...Array.from(opcionesCompra,([id,label])=>({id,label,Icon:LandPlotIcon}))].map(({id,label,Icon})=>{
    const seleccionado=venta===id;
    return <button type="button" key={id} aria-pressed={seleccionado} onClick={()=>elegirCompra(id)} className={'inline-flex min-h-14 min-w-0 items-center gap-3 rounded-xl border px-4 py-2.5 text-left text-sm font-semibold transition-colors focus-visible:ring-2 focus-visible:ring-brass-400 sm:min-w-[180px] '+(seleccionado?'border-ink-800 bg-ink-800 text-white shadow-sm':'border-slateux-200 bg-white text-ink-700 hover:border-brass-400 hover:bg-brass-50')}>
    <span className={'flex h-9 w-9 shrink-0 items-center justify-center rounded-lg '+(seleccionado?'bg-white/10 text-brass-400':'bg-brass-50 text-brass-600')}><Icon className="h-5 w-5"/></span>
    <span className="min-w-0 flex-1 break-words">{label}</span>{seleccionado&&<CheckCircle2 className="h-4 w-4 shrink-0 text-brass-400"/>}</button>;
   })}
  </div>
  {errorCompras&&<p className="text-xs text-slateux-600">No se pudo consultar el listado completo de lotes. Se muestran las compras disponibles en el historial.</p>}
 </div>
 <div className="space-y-3 p-4"><div className="flex flex-wrap gap-2" aria-label="Filtrar historial por estado">{([{id:'TODOS',t:'Todos'},{id:'PENDIENTE',t:'En revisión'},{id:'APROBADO',t:'Aprobados'},{id:'RECHAZADO',t:'Rechazados'},{id:'OBSERVADA',t:'Observados'},{id:'SUBSANADA',t:'Subsanados'}] as const).map(t=><button type="button" key={t.id} aria-pressed={filtro===t.id} onClick={()=>setFiltro(t.id)} className={'rounded-full border px-4 py-2 text-xs font-semibold transition '+(filtro===t.id?'border-ink-800 bg-ink-800 text-white':'border-slateux-200 bg-white text-ink-700 hover:bg-slateux-50')}>{t.t} ({porCompra.filter(v=>t.id==='TODOS'||v.estado===t.id||(t.id==='PENDIENTE'&&v.estado==='SUBSANADA')||(t.id==='SUBSANADA'&&v.tipo==='voucher'&&!!v.v.subsanado)).length})</button>)}</div>
 {!visibles.length?<p className="py-8 text-center text-sm text-slateux-600">No hay comprobantes en esta selección.</p>:<div className="overflow-x-auto rounded-lg border border-slateux-200"><table className="w-full min-w-[700px] text-left text-sm"><thead className="bg-slateux-50 text-xs text-slateux-600"><tr>{['Fecha de registro','Tipo de pago','Comprobante','Importe','Estado','Acciones'].map(t=><th key={t} scope="col" className="px-3 py-3">{t}</th>)}</tr></thead><tbody className="divide-y divide-slateux-100">
 {visibles.map(item=>item.tipo==='voucher'?<Fila key={'voucher-'+item.v.idVoucher} v={item.v} cuentas={datos?.cuentas??[]} onSubsanado={()=>{setFiltro('TODOS');setVersion(n=>n+1)}} abierto={detalle===item.v.idVoucher} onDetalle={()=>verDetalle(item.v)} reintentar={!!destinoReintento(item.v)} bloqueado={bloqueado} onReintento={()=>abrirReintento(item.v)}/>:<FilaAmortizacion key={item.a.idCarga} a={item.a} abierto={detalleAmortizacion===item.a.idCarga||(item.a.idVoucher!=null&&detalle===item.a.idVoucher)} onDetalle={()=>{setDetalle(null);setDetalleAmortizacion(d=>d===item.a.idCarga?null:item.a.idCarga);}}/>)}</tbody></table></div>}
 </div></Card></section>}</>}
 {recibido&&<ModalPagoRecibido resumen={recibido} actualizando={cargando||!!error||!comprobantes.some(v=>v.idVoucher===recibido.idVoucher)} onNuevo={()=>{setInicioCuota(recibido.idVenta);setReintento(undefined);setIntento(n=>n+1);setRecibido(null);setBloqueado(false);setVersion(v=>v+1);}} onSalir={()=>{setInicioCuota(undefined);setReintento(undefined);setIntento(n=>n+1);setRecibido(null);setBloqueado(false);setRegistrando(false);setVenta('TODAS');setFiltro('TODOS');setDetalle(recibido.idVoucher);setIrAlHistorial(true);}}/>}
 </div>;
}
function Fila({v,abierto,onDetalle,reintentar,bloqueado,onReintento,cuentas,onSubsanado}:{v:PortalVoucher;cuentas:PortalCuentaReceptora[];onSubsanado:()=>void;abierto:boolean;onDetalle:()=>void;reintentar:boolean;bloqueado:boolean;onReintento:()=>void}){
 const Icon=v.estadoVoucher==='PENDIENTE'?Hourglass:v.estadoVoucher==='APROBADO'?CheckCircle2:XCircle;
 return <><tr className="hover:bg-slateux-50/60"><td className="px-3 py-3"><span className="flex items-center gap-2 whitespace-nowrap"><CalendarDays className="h-4 w-4 text-slateux-500"/>{formatDate(v.fechaRegistro)}</span></td><td className="px-3 py-3 font-medium">{concepto(v)}<p className="text-xs font-normal text-slateux-500">{v.codigoVenta}</p></td><td className="max-w-[220px] px-3 py-3"><span className="flex items-center gap-2"><FileText className="h-4 w-4 shrink-0 text-slateux-500"/><span className="truncate" title={nombreComprobante(v)}>{nombreComprobante(v)}</span></span></td><td className="whitespace-nowrap px-3 py-3 font-semibold tabular-nums">{formatCurrency(v.monto)}</td><td className="px-3 py-3"><span className={'inline-flex items-center gap-1 whitespace-nowrap rounded-full px-2.5 py-1 text-xs font-semibold '+(v.observacionPendiente?'bg-warn-50 text-warn-700':v.subsanado&&v.estadoVoucher==='PENDIENTE'?'bg-violet-50 text-violet-700':tonos[v.estadoVoucher])}><Icon className="h-3.5 w-3.5"/>{v.observacionPendiente?'Observado':v.subsanado&&v.estadoVoucher==='PENDIENTE'?'Subsanado':etiquetas[v.estadoVoucher]}</span></td><td className="px-3 py-3"><button type="button" aria-label={'Ver detalle '+v.codigoVoucher} aria-expanded={abierto} onClick={onDetalle} className="rounded-md border border-slateux-200 p-2 text-ink-700 hover:bg-white"><Eye className="h-4 w-4"/></button></td></tr>
 {abierto&&<tr><td colSpan={6} className="bg-slateux-50 px-4 py-4"><div className="space-y-4 rounded-xl border border-slateux-200 bg-white p-4 text-sm shadow-sm"><div className="flex flex-wrap items-center justify-between gap-3 border-b border-slateux-100 pb-3"><div><p className="text-xs font-semibold uppercase tracking-wide text-slateux-500">Detalle del pago</p><p className="mt-1 text-lg font-bold text-ink-800">{concepto(v)}</p><p className="text-xs text-slateux-600">{v.codigoVenta}</p></div><div className="rounded-lg bg-brass-50 px-4 py-2 text-right"><p className="text-xs text-slateux-600">Importe presentado</p><p className="text-xl font-bold text-ink-800">{formatCurrency(v.monto)}</p></div></div><dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{[['Medio de pago',v.metodoPago],['Cuenta receptora',v.cuentaDeclarada??'No registrada'],['Fecha de operación',formatDate(v.fechaOperacion)],['Número de operación',v.numeroOperacion??'No corresponde'],['Comprobante',nombreComprobante(v)],['Referencia',v.codigoVoucher]].map(([t,d])=><div key={t} className="min-w-0 rounded-lg bg-slateux-50 p-3"><dt className="flex items-center justify-between gap-2 text-xs text-slateux-600">{t}{t==='Comprobante'&&<VerVoucher ruta={'/portal-cliente/vouchers/'+v.idVoucher+'/url-firmada'}/>}</dt><dd className="mt-1 break-words font-semibold text-ink-800">{d}</dd></div>)}</dl>{v.subsanado&&<p className="text-xs text-violet-700">Datos subsanados por el cliente. {v.estadoVoucher==='PENDIENTE'?'Pendiente de nueva revisión financiera.':'Se conserva el historial de la corrección.'}</p>}{v.estadoPrepago==='REVERTIDA'&&<p className="text-warn-700">Imputación rectificada; no representa una devolución.</p>}{v.estadoVoucher==='APROBADO'&&<p>Importe aplicado: {formatCurrency(v.montoAplicado)}. Consulta el saldo en <Link className="underline" to="/portal/cronograma">Mi cronograma</Link>.</p>}{v.estadoVoucher==='PENDIENTE'&&!v.observacionPendiente&&<p>Tu comprobante está en revisión. No necesitas realizar otro pago para esta cuota.</p>}{v.observacionPendiente&&<SubsanarDatosVoucher key={v.idObservacion??v.idVoucher} v={v} cuentas={cuentas} onSubsanado={onSubsanado}/>}{v.estadoVoucher==='RECHAZADO'&&<><p className="text-danger-700">Motivo: {v.motivoRechazo??'Consulta el detalle con Finanzas.'}</p>{reintentar?<Button size="sm" variant="secondary" disabled={bloqueado} icon={<ArrowRight className="h-4 w-4"/>} onClick={onReintento}>Registrar nuevo comprobante</Button>:<p>Este intento ya no admite otro comprobante. Consulta el estado actual de la cuota.</p>}</>}</div></td></tr>}</>;
}

function SubsanarDatosVoucher({v,cuentas,onSubsanado}:{v:PortalVoucher;cuentas:PortalCuentaReceptora[];onSubsanado:()=>void}){
 const [cuenta,setCuenta]=useState(String(v.idCuentaDeclarada??'')),[fecha,setFecha]=useState(v.fechaOperacion?.slice(0,10)??''),[referencia,setReferencia]=useState(v.numeroOperacion??''),[confirmo,setConfirmo]=useState(false),[guardando,setGuardando]=useState(false),[error,setError]=useState(''),[enviado,setEnviado]=useState(false);
 const compatibles=cuentas.filter(c=>c.metodos.includes(v.idMetodoPago??-1));
 const efectivo=v.codigoMetodo==='EFECTIVO';
 const [archivo,setArchivo]=useState<File|null>(null),[reemplazar,setReemplazar]=useState(false);
 const archivoValido=archivo!=null&&archivo.size>0&&archivo.size<=5242880&&archivo.name.length<=255&&['application/pdf','image/jpeg','image/png','image/webp'].includes(archivo.type);
 const hoy=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const valido=compatibles.some(c=>c.idCuenta===Number(cuenta))&&fecha>= '2000-01-01'&&fecha<=hoy&&(!efectivo?!!referencia.trim():true)&&confirmo&&(!reemplazar||efectivo||archivoValido);
 const enviar=async()=>{if(!valido||guardando||enviado)return;setGuardando(true);setError('');try{
 const ruta='/portal-cliente/vouchers/'+v.idVoucher;
 const evidencia=efectivo?crearDeclaracionEfectivo({venta:v.codigoVenta,concepto:concepto(v),monto:v.monto,cuenta:compatibles.find(c=>c.idCuenta===Number(cuenta))?.nombre??'',fecha}):reemplazar?archivo:null;
 let idCarga:string|null=null;
 if(evidencia){
 const carga=await portalCorePost<PortalCargaVoucher>(ruta+'/preparar-subsanacion',{nombreArchivo:evidencia.name,tipoMime:evidencia.type,tamanioBytes:evidencia.size});
 const token=new URL(carga.urlCarga).searchParams.get('token');
 if(!token||carga.bucket!=='vouchers-ventas-private'||carga.tipoMime!==evidencia.type)throw new Error('Carga privada no autorizada.');
 const {error:fallo}=await supabase.storage.from(carga.bucket).uploadToSignedUrl(carga.claveArchivo,token,evidencia,{contentType:evidencia.type,upsert:false});
 if(fallo)throw new Error('No se pudo cargar el comprobante corregido.');
 idCarga=carga.idCarga;
 }
 await portalCorePost(ruta+'/subsanar-datos',{idCuenta:Number(cuenta),fechaOperacion:fecha,numeroOperacion:efectivo?null:referencia.trim(),idCarga});setEnviado(true);onSubsanado();}catch(e){setError(e instanceof Error?e.message:'No se pudo subsanar.');}finally{setGuardando(false);}};
 return <section className="space-y-3 rounded-lg border border-amber-200 bg-amber-50 p-4"><h3 className="font-semibold">Subsanar datos del mismo pago</h3><p>Motivo: {v.motivoObservacion}</p><p className="text-xs">{efectivo?'Corrige la caja y fecha. Se generará una nueva declaración de efectivo sin modificar el importe ni registrar otro pago.':'Corrige los datos o reemplaza el voucher. No realices otra transferencia; se conserva el importe original.'}</p>
 <label className="block text-xs font-semibold">Cuenta receptora<select className="mt-1 w-full rounded-lg border bg-white p-2" value={cuenta} onChange={e=>setCuenta(e.target.value)} disabled={guardando||enviado}><option value="">Seleccionar cuenta</option>{compatibles.map(c=><option value={c.idCuenta} key={c.idCuenta}>{c.nombre}</option>)}</select></label>
 <label className="block text-xs font-semibold">Fecha de operación<input type="date" min="2000-01-01" max={hoy} className="mt-1 w-full rounded-lg border bg-white p-2" value={fecha} onChange={e=>setFecha(e.target.value)} disabled={guardando||enviado}/></label>
 {!efectivo&&<label className="block text-xs font-semibold">Número de operación<input maxLength={100} className="mt-1 w-full rounded-lg border bg-white p-2" value={referencia} onChange={e=>setReferencia(e.target.value)} disabled={guardando||enviado}/></label>}
 {!efectivo&&<div className="space-y-2 rounded-lg border border-amber-200 bg-white p-3"><label className="flex items-center gap-2 text-xs font-semibold"><input type="checkbox" checked={reemplazar} onChange={e=>{setReemplazar(e.target.checked);setArchivo(null);setConfirmo(false);}} disabled={guardando||enviado}/> Reemplazar comprobante por uno corregido</label>{reemplazar&&<><input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" onChange={e=>{setArchivo(e.target.files?.[0]??null);setConfirmo(false);}} disabled={guardando||enviado} className="block w-full text-xs"/><p className="text-xs">PDF, JPG, PNG o WEBP hasta 5 MB.</p>{archivo&&!archivoValido&&<p role="alert" className="text-xs text-danger-700">Formato o tamaño no permitido.</p>}</>}</div>}
 <label className="flex items-start gap-2 text-xs"><input type="checkbox" checked={confirmo} onChange={e=>setConfirmo(e.target.checked)} disabled={guardando||enviado}/> {efectivo?'Confirmo que la caja y la fecha corregidas corresponden al pago en efectivo original.':reemplazar?'Confirmo que el nuevo comprobante corresponde al mismo pago.':'Confirmo que el comprobante original es válido y que los datos corregidos corresponden al mismo pago.'}</label>
 {error&&<p role="alert" className="text-red-700 text-xs">{error}</p>}{enviado?<p className="text-green-700">Corrección enviada a Finanzas.</p>:<button type="button" className="rounded-lg bg-slate-900 px-4 py-2 text-xs font-semibold text-white disabled:opacity-40" disabled={!valido||guardando} onClick={()=>void enviar()}>{guardando?'Enviando…':'Enviar corrección'}</button>}</section>;
}
function FilaAmortizacion({a,abierto,onDetalle}:{a:PortalAmortizacionHistorial;abierto:boolean;onDetalle:()=>void}){
 const estado=estadoAmortizacion(a),aplicada=a.estado==='APLICADA';
 const etiquetas:Record<PortalAmortizacionHistorial['estado'],string>={RECIBIDA:'En revisión',VERIFICADA:'Verificada',OBSERVADA:'Observada',RECHAZADA:'Rechazada',APLICADA:'Aprobada',RECTIFICADA:'Rectificada'};
 const color=estado==='APROBADO'?'bg-success-50 text-success-700':estado==='RECHAZADO'?'bg-danger-50 text-danger-700':estado==='OBSERVADA'?'bg-violet-50 text-violet-700':estado==='RECTIFICADA'?'bg-slateux-100 text-slateux-700':'bg-warn-50 text-warn-700';
 return <><tr className="hover:bg-slateux-50/60"><td className="px-3 py-3"><span className="flex items-center gap-2 whitespace-nowrap"><CalendarDays className="h-4 w-4 text-slateux-500"/>{formatDate(a.fechaRegistro)}</span></td>
 <td className="px-3 py-3 font-medium">{modalidadAmortizacion(a)}<p className="text-xs font-normal text-slateux-500">{a.codigoVenta} · {a.codigoSolicitud}</p></td>
 <td className="max-w-[220px] px-3 py-3"><span className="flex items-center gap-2"><FileText className="h-4 w-4 shrink-0 text-slateux-500"/><span className="truncate" title={a.nombreArchivo}>{a.nombreArchivo}</span></span></td>
 <td className="whitespace-nowrap px-3 py-3 font-semibold tabular-nums">{formatCurrency(a.monto)}</td><td className="px-3 py-3"><span className={'inline-flex items-center gap-1 whitespace-nowrap rounded-full px-2.5 py-1 text-xs font-semibold '+color}>{etiquetas[a.estado]}</span></td>
 <td className="px-3 py-3"><button type="button" aria-label={'Ver detalle '+a.codigoSolicitud} aria-expanded={abierto} onClick={onDetalle} className="rounded-md border border-slateux-200 p-2 text-ink-700 hover:bg-white"><Eye className="h-4 w-4"/></button></td></tr>
 {abierto&&<tr><td colSpan={6} className="bg-slateux-50 px-4 py-4"><div className="space-y-3 rounded-xl border border-slateux-200 bg-white p-4 text-sm">
 <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">{modalidadAmortizacion(a)} · {etiquetas[a.estado]}</h3><VerVoucher ruta={'/portal-cliente/amortizaciones/evidencias/'+a.idCarga+'/url-firmada'}/></div>
 <dl className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{[['Código de operación',a.codigoSolicitud],['Código de pago',a.codigoPago??'Aún no generado'],['Medio de pago',a.metodo],['Cuenta receptora',a.cuenta??'No registrada'],['Fecha bancaria',formatDate(a.fechaOperacion)],['Número de operación',a.numeroOperacion],['Capital anterior',formatCurrency(a.capitalAntes)],['Capital posterior',formatCurrency(a.capitalDespues)],['Cuota de referencia',formatCurrency(a.cuotaReferencia)],['Cuotas restantes',String(a.cantidadCuotas)],['Ahorro de intereses',formatCurrency(a.ahorro)]].map(([t,v])=><div key={t} className="rounded-lg bg-slateux-50 p-3"><dt className="text-xs text-slateux-600">{t}</dt><dd className="mt-1 break-words font-semibold">{v}</dd></div>)}</dl>
 <p>{aplicada?'Esta amortización fue aplicada. El cronograma oficial refleja el nuevo saldo.':a.estado==='RECTIFICADA'?'Esta imputación fue rectificada. Los importes históricos no representan el saldo vigente.':'Los importes del nuevo cronograma son una propuesta histórica. No modifican el saldo oficial hasta la aprobación financiera.'}</p>
 {a.mensaje&&<p className="rounded-lg bg-warn-50 p-3">{a.mensaje}</p>}
 {aplicada&&<Link className="font-semibold underline" to="/portal/cronograma">Consultar cronograma</Link>}
 </div></td></tr>}</>;
}

/** Se firma al pulsar Ver; jamás se almacena el enlace en el historial. */
function VerVoucher({ruta}:{ruta:string}){
 const [cargando,setCargando]=useState(false),[error,setError]=useState('');
 async function ver(){
  if(cargando)return;
  const ventana=window.open('about:blank','_blank');
  if(!ventana){setError('Permite ventanas emergentes para abrir el comprobante.');return;}
  ventana.opener=null;
  setCargando(true);setError('');
  try{
   const enlace=await portalCoreGet<{urlLectura:string;tipoMime:string;expiresInSeconds:number}>(ruta);
   const url=new URL(enlace.urlLectura);
   if(url.protocol!=='https:'||!url.hostname.endsWith('.supabase.co')||url.username||url.password||!url.pathname.startsWith('/storage/v1/object/sign/vouchers-ventas-private/')||!url.searchParams.has('token')||!['application/pdf','image/jpeg','image/png','image/webp'].includes(enlace.tipoMime)||enlace.expiresInSeconds<=0||enlace.expiresInSeconds>900)throw new Error('Enlace privado no válido.');
   if(!ventana.closed)ventana.location.replace(url.href);
  }catch(e){ventana.close();setError(e instanceof Error?e.message:'No se pudo abrir el comprobante.');}finally{setCargando(false);}
 }
 return <span className="inline-flex flex-col items-end gap-1"><button type="button" disabled={cargando} onClick={()=>void ver()} className="inline-flex shrink-0 items-center gap-1.5 rounded-md border border-slateux-200 bg-white px-2.5 py-1.5 text-xs font-semibold text-ink-800 hover:bg-slateux-100 disabled:opacity-50"><Eye className="h-3.5 w-3.5"/>{cargando?'Abriendo…':'Ver'}</button>{error&&<span role="alert" className="max-w-[220px] text-right text-xs text-danger-700">{error}</span>}</span>;
}

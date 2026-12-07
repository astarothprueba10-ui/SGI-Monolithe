import {useEffect,useState} from 'react';
import {useLocation} from 'react-router-dom';
import {Wallet,CalendarCheck,CalendarPlus,CalendarClock,TrendingDown,CheckCircle2,ArrowLeft,ChevronRight} from 'lucide-react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {RegistrarPagoForm} from './RegistrarPagoForm';
import {CuentasParaPago} from './CuentasParaPago';
import {PagoCapitalForm} from './PagoCapitalForm';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {portalFlujoPrepago,type EstadoFlujoPrepago} from '../../lib/portalFlujoPrepago';
import type {PortalCronogramaResponse} from '../../types/portal-cronograma';
import type {PortalOpcionOperacion,PortalMetodoPago,DestinoVoucher,PortalCuentaReceptora,ResumenPagoRecibido} from '../../types/portal-vouchers';
import {fechaLima} from '../../utils/cuotasPrepago';
import {formatCurrency} from '../../utils/format';

type Tipo='CUOTA'|'ADELANTO'|'REDUCIR_PLAZO'|'REDUCIR_CUOTA'|'LIQUIDACION_TOTAL'|'INICIAL';
const acciones=[
 {id:'CUOTA',titulo:'Pago de cuota',detalle:'Paga las obligaciones de tu cronograma.',Icon:CalendarCheck},
 {id:'ADELANTO',titulo:'Adelanto de cuotas',detalle:'Adelanta mensualidades sin recalcular los intereses.',Icon:CalendarPlus},
 {id:'REDUCIR_PLAZO',titulo:'Amortización · Reducir plazo',detalle:'Termina de pagar antes y ahorra intereses.',Icon:CalendarClock},
 {id:'REDUCIR_CUOTA',titulo:'Amortización · Reducir cuota',detalle:'Disminuye el importe de tus próximas mensualidades.',Icon:TrendingDown},
 {id:'LIQUIDACION_TOTAL',titulo:'Liquidación anticipada',detalle:'Cancela el saldo total de tu financiamiento.',Icon:CheckCircle2},
 {id:'INICIAL',titulo:'Pago de inicial',detalle:'Completa el saldo de tu inicial adicional.',Icon:Wallet}
] as const;
type Props={inicioCuota?:number;onPagoRecibido?:(r:ResumenPagoRecibido)=>void;cuentas?:PortalCuentaReceptora[];onPasoCambio?:(activo:boolean)=>void;operaciones:PortalOpcionOperacion[];metodos:PortalMetodoPago[];reintento?:{idVenta:number;destino:DestinoVoucher;idCuota:number|null;motivo:string};onBloqueoCambio:(v:boolean)=>void;actualizando:boolean;onRegistrado:()=>void};
function opcionesDisponibles(o:PortalOpcionOperacion){
 return acciones.filter(a=>a.id==='INICIAL'?o.saldoInicial>0:a.id==='ADELANTO'?o.cuotas.some(c=>c.saldo>0&&!c.enRevision&&c.fechaVencimiento>fechaLima()):o.cuotas.some(c=>c.saldo>0));
}
function HistorialCapital({datos,onAbrir}:{datos:EstadoFlujoPrepago|null;onAbrir:(id:Tipo)=>void}){
 const items=datos?.items.filter(q=>!q.aplicada&&!q.rectificada&&q.estado!=='EXPIRADA'&&(q.estado!=='SIMULADA'||q.vigenteHoy))??[];
 if(!items.length)return null;
 return <div className="space-y-2">{items.map(q=><div key={q.idSolicitud} className="flex flex-wrap items-center justify-between gap-2 rounded-field border border-slateux-200 p-3 text-sm">
 <div><p className="font-semibold">{acciones.find(a=>a.id===q.modalidad)?.titulo}</p><p className="text-xs text-slateux-600">{formatCurrency(q.montoCotizado)} · {q.evidencia?.estado==='RECIBIDA'?'En revisión':q.evidencia?.estado==='OBSERVADA'?'Observado':q.estado==='RECHAZADA'?'Rechazado':q.evidencia?.estado==='VERIFICADA'?'Verificado, pendiente de aplicación':'Pendiente de comprobante'}</p>{q.evidencia?.mensaje&&<p className="mt-1 text-xs">{q.evidencia.mensaje}</p>}</div>
 {!['RECHAZADA'].includes(q.estado)&&<Button size="sm" variant="secondary" onClick={()=>onAbrir(q.modalidad)}>Ver pago</Button>}</div>)}</div>;
}
export function SelectorNuevoPago({operaciones,metodos,reintento,onBloqueoCambio,actualizando,onRegistrado,cuentas=[],onPasoCambio,inicioCuota,onPagoRecibido}:Props){
 const location=useLocation();const elegibles=operaciones.filter(o=>o.planActivo&&(o.saldoInicial>0||o.cuotas.some(c=>c.saldo>0)));
 const [venta,setVenta]=useState(()=>reintento?.idVenta??inicioCuota??Number(new URLSearchParams(location.search).get('venta')));
 const o=venta>0?elegibles.find(x=>x.idVenta===venta):elegibles[0];
 const [tipo,setTipo]=useState<Tipo>(reintento?.destino??'CUOTA'),[paso,setPaso]=useState(!!reintento||!!inicioCuota),[bloqueo,setBloqueo]=useState(false);
 const [crono,setCrono]=useState<PortalCronogramaResponse|null>(null),[estado,setEstado]=useState<EstadoFlujoPrepago|null>(null),[error,setError]=useState<string|null>(null),[revision,setRevision]=useState(0);
 useEffect(()=>{onBloqueoCambio(bloqueo);},[bloqueo,onBloqueoCambio]);
 useEffect(()=>{onPasoCambio?.(paso||!!reintento);},[paso,reintento,onPasoCambio]);
 useEffect(()=>{if(!o)return;const ctrl=new AbortController();setEstado(null);setError(null);
 void portalFlujoPrepago.estado(o.idVenta,ctrl.signal).then(r=>{if(!ctrl.signal.aborted)setEstado(r)}).catch(e=>{if(!ctrl.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar el estado de pagos.')});
 return()=>ctrl.abort();},[o?.idVenta,revision]);
 useEffect(()=>{if(!paso||tipo==='CUOTA'||tipo==='INICIAL')return;const ctrl=new AbortController();setCrono(null);setError(null);
 void portalCoreGet<PortalCronogramaResponse>('/portal-cliente/cronograma',ctrl.signal).then(r=>{if(!ctrl.signal.aborted)setCrono(r)}).catch(e=>{if(!ctrl.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar el cronograma.')});return()=>ctrl.abort();},[paso,tipo,o?.idVenta,revision]);
 if(reintento)return <div className="space-y-4"><CuentasParaPago cuentas={cuentas}/><RegistrarPagoForm onPagoRecibido={onPagoRecibido} cuentas={cuentas} operaciones={operaciones} metodos={metodos} reintento={reintento} onBloqueoCambio={onBloqueoCambio} actualizando={actualizando} onRegistrado={onRegistrado}/></div>;
 if(!o)return <Card className="space-y-3 p-5"><p className="text-sm text-slateux-600">{elegibles.length?'La compra seleccionada no tiene pagos disponibles.':'No tienes pagos pendientes en compras con financiamiento vigente.'}</p>{elegibles.length>0&&<Button onClick={()=>{setVenta(0);setPaso(false);setTipo('CUOTA');}}>Elegir otra compra</Button>}</Card>;
 const disponibles=opcionesDisponibles(o),seleccion=tipo;
 const op=crono?.items.find(x=>x.idVenta===o.idVenta);
 const recargar=()=>{setRevision(v=>v+1);onRegistrado();};
 const cambiarTipo=(t:Tipo)=>{setTipo(t);setPaso(true)};
 if(paso&&seleccion){
 const normal=seleccion==='CUOTA'||seleccion==='INICIAL'||seleccion==='ADELANTO';
 const futuro=seleccion==='ADELANTO'?{...o,cuotas:o.cuotas.filter(c=>!c.enRevision&&op?.cuotas.some(q=>q.idCuota===c.idCuota&&q.estadoCalculado==='PENDIENTE'&&q.fechaVencimiento>fechaLima()&&Math.round(q.saldoCuota*100)===Math.round(q.montoCuota*100)&&q.abonadoConfirmado===0))}:o;
 return <div className="space-y-3"><Button variant="ghost" disabled={bloqueo} icon={<ArrowLeft className="h-4 w-4"/>} onClick={()=>setPaso(false)}>Cambiar tipo de pago</Button>
 <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-ink-800 p-5 text-white shadow-sm"><div className="flex items-center gap-3"><span className="rounded-xl bg-white/10 p-3 text-brass-400"><Wallet className="h-6 w-6"/></span><div><p className="text-xs font-semibold uppercase tracking-widest text-brass-400">Registrar pago</p><h2 className="mt-1 text-xl font-bold">{acciones.find(a=>a.id===seleccion)?.titulo}</h2></div></div><div className="rounded-xl border border-white/20 bg-white/5 px-4 py-2"><p className="text-xs text-white/75">{o.proyecto}</p><p className="font-semibold">{o.manzana?'Manzana '+o.manzana.replace(/^MZ-?/i,'')+' · ':''}Lote {o.numeroLote}</p></div></div>
 {normal&&<CuentasParaPago cuentas={cuentas}/>}
 {!normal&&estado?.habilitado&&<CuentasParaPago cuentas={cuentas}/>}

 {normal?(seleccion==='ADELANTO'&&!op?<Card className="p-5"><p role={error?'alert':'status'} className="text-sm">{error??'Consultando las cuotas futuras…'}</p>{error&&<Button size="sm" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button>}</Card>:<>{seleccion==='ADELANTO'&&<p className="text-sm text-slateux-600">Selecciona una cuota futura completa. El importe y los intereses pactados no cambian.</p>}<RegistrarPagoForm onPagoRecibido={onPagoRecibido} cuentas={cuentas} key={o.idVenta+'-'+seleccion} tipoPago={seleccion} operaciones={[futuro]} metodos={metodos} actualizando={actualizando} onBloqueoCambio={setBloqueo} onRegistrado={recargar}/></>):op&&estado?<PagoCapitalForm key={o.idVenta+'-'+seleccion} operacion={op} modo={seleccion} estado={estado} onBloqueoCambio={setBloqueo} onRegistrado={recargar}/>:<Card className="p-5"><p role={error?'alert':'status'} className="text-sm">{error??'Consultando tu financiamiento…'}</p>{error&&<Button size="sm" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button>}</Card>}</div>;
 }
 return <Card as="section"><CardHeader title="Registrar nuevo pago" description={'Selecciona el tipo de pago · '+(o.manzana?'Manzana '+o.manzana+' · ':'')+'Lote '+o.numeroLote} icon={<Wallet className="h-5 w-5 text-brass-500"/>}/>
 <div className="space-y-4 p-4 sm:p-5">{elegibles.length>1&&<label className="block text-sm font-semibold">Selecciona tu compra<select className="mt-1 block w-full rounded-field border border-slateux-300 p-3" value={o.idVenta} onChange={e=>{setVenta(Number(e.target.value));setTipo('CUOTA');}}>{elegibles.map(x=><option key={x.idVenta} value={x.idVenta}>{x.manzana?'Manzana '+x.manzana+' · ':''}Lote {x.numeroLote} · {x.proyecto}</option>)}</select></label>}
 <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5" aria-label="Tipos de pago">
 {disponibles.map(({id,titulo,detalle,Icon})=><button type="button" key={id} disabled={actualizando||bloqueo} onClick={()=>cambiarTipo(id)} className={'group relative flex min-h-[132px] flex-col items-start gap-2 rounded-xl border p-4 text-left shadow-sm transition-all hover:-translate-y-0.5 hover:border-brass-500 hover:shadow-md focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brass-400 disabled:opacity-60 '+(id==='CUOTA'?'border-brass-400 bg-brass-50/60':'border-slateux-200 bg-white')}>
 <span className="rounded-lg bg-brass-50 p-2 text-brass-600"><Icon className="h-5 w-5"/></span><span className="pr-4 text-sm font-bold leading-snug text-ink-800">{titulo}</span><span className="pr-4 text-xs leading-relaxed text-slateux-600">{detalle}</span><ChevronRight className="absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-brass-600 transition-transform group-hover:translate-x-1"/></button>)}</div>
  <HistorialCapital datos={estado} onAbrir={cambiarTipo}/>
 </div></Card>;
}

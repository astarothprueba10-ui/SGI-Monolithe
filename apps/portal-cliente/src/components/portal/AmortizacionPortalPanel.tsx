import {useEffect,useRef,useState} from 'react';
import {CalculatorIcon} from 'lucide-react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {ApiError} from '../../lib/apiClient';
import {Link} from 'react-router-dom';
import {formatCurrency} from '../../utils/format';
import {fechaLima,opcionesCuotas} from '../../utils/cuotasPrepago';
import {portalPrepago} from '../../lib/portalPrepago';
import {abonoValido,modalidades,montoSolicitud,puedeSolicitar} from '../../utils/prepago';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ModalidadPrepago,ProyeccionPrepago} from '../../types/portal-prepago';
import {ComparacionPrepago} from './ComparacionPrepago';
import {SeguimientoPrepago} from './SeguimientoPrepago';
import {FlujoAmortizacionPortal} from './FlujoAmortizacionPortal';

export function AmortizacionPortalPanel({operacion}:{operacion:PortalCronogramaOperacion}) {
 const [modo,setModo]=useState<ModalidadPrepago>('REDUCIR_PLAZO');
 const [adelanto,setAdelanto]=useState(false);
 const [cantidad,setCantidad]=useState(0);
 const [r,setR]=useState<ProyeccionPrepago|null>(null);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(false);
 const req=useRef<AbortController|null>(null);
 const permitido=puedeSolicitar(operacion);
 useEffect(()=>()=>req.current?.abort(),[]);
 const cuotas=operacion.cuotas.map(c=>({numero:c.numero,vencimiento:c.fechaVencimiento,importe:c.montoCuota,capital:c.capital,saldo:c.saldoCuota,abonado:c.abonadoConfirmado,estado:c.estadoCalculado}));
 const opciones=opcionesCuotas(cuotas,fechaLima(),adelanto);
 const seleccion=opciones.find(o=>o.cantidad===cantidad);
 const monto=seleccion?seleccion.importe.toFixed(2):'';
 const valido=!adelanto&&abonoValido(modo,monto);
 const referencia=JSON.stringify(opciones);
 useEffect(()=>{req.current?.abort();setR(null);setError(null);setCargando(false);setCantidad(0);},[operacion.idVenta,operacion.financiamiento?.idPlanPago,referencia]);
 function limpiar(){req.current?.abort();setR(null);setError(null);setCargando(false);}
 async function calcular(){
  if(!permitido||!valido||cargando)return;
  limpiar();const c=new AbortController();req.current=c;setCargando(true);
  try{const p=await portalPrepago.proyectar(operacion.idVenta,modo,montoSolicitud(modo,monto),c.signal);
   if(!c.signal.aborted)setR(p);}
  catch(e){if(!c.signal.aborted)setError(e instanceof ApiError&&e.status===409?e.message+' Puedes solicitar atención de Finanzas.':e instanceof Error?e.message:'No se pudo calcular.');}
  finally{if(!c.signal.aborted)setCargando(false);}
 }
 return <div className="space-y-4">
 {permitido&&<Card as="section"><CardHeader title="Amortiza tu financiamiento" description="Compara cómo cambiarían tus cuotas o plazo." icon={<CalculatorIcon className="h-5 w-5"/>}/>
 <div className="space-y-4 p-4 sm:p-5">
 <p className="rounded-field border border-sky-200 bg-sky-50 p-3 text-sm text-sky-900">Simula el cambio antes de decidir. Una estimación no es una autorización de depósito ni modifica el cronograma.</p>
 <fieldset className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4"><legend className="mb-2 text-sm font-semibold text-ink-800">¿Qué deseas hacer?</legend>
 <label className={'flex cursor-pointer items-center gap-2 rounded-xl border p-3 text-sm '+(adelanto?'border-ink-800 bg-brass-50':'border-slateux-200')}>
 <input type="radio" name="modalidad-prepago" checked={adelanto} onChange={()=>{limpiar();setCantidad(0);setAdelanto(true);}}/>Adelantar cuotas</label>
 {(Object.keys(modalidades) as ModalidadPrepago[]).map(m=><label key={m} className={'flex cursor-pointer items-center gap-2 rounded-xl border p-3 text-sm '+(!adelanto&&modo===m?'border-ink-800 bg-brass-50':'border-slateux-200')}>
 <input type="radio" name="modalidad-prepago" checked={!adelanto&&modo===m} onChange={()=>{limpiar();setCantidad(0);setAdelanto(false);setModo(m);}}/>{modalidades[m]}</label>)}</fieldset>
 {(adelanto||modo!=='LIQUIDACION_TOTAL')&&<label className="block text-sm font-semibold text-ink-800">{adelanto?'Cuotas a adelantar':'Cuotas equivalentes a amortizar'}
 <select value={seleccion?cantidad:0} onChange={e=>{limpiar();setCantidad(Number(e.target.value));}} className="mt-2 block w-full rounded-field border border-slateux-300 p-3 sm:max-w-md">
 <option value={0}>Seleccionar cantidad</option>{opciones.map(o=><option key={o.cantidad} value={o.cantidad}>{o.cantidad} {o.cantidad===1?'cuota':'cuotas'} · {formatCurrency(o.importe)}</option>)}</select>
 {seleccion&&<span className="mt-2 block text-xs font-normal text-slateux-600">{(seleccion.cantidad===1?'Cuota ':'Cuotas ')+seleccion.numeros.join(', ')} · {adelanto?'Total de cuotas':'Capital referencial'}: <strong>{formatCurrency(seleccion.importe)}</strong></span>}
 {!opciones.length&&<span className="mt-2 block text-xs text-sky-900">No hay cuotas futuras completas disponibles para esta modalidad.</span>}</label>}
 {adelanto?<div className="rounded-field border border-sky-200 bg-sky-50 p-3 text-sm text-sky-900">El adelanto mantiene el cronograma y los intereses pactados. {seleccion&&<Link to="/portal/pagos" className="font-semibold underline">Ir a Pagos para registrar las cuotas seleccionadas</Link>}</div>:
 <><p className="text-xs text-slateux-600">{modo==='LIQUIDACION_TOTAL'?'El importe se calcula según el saldo vigente.':'El total de cuotas elegido es una referencia de capital, no un pago de esas cuotas. El nuevo plazo y los intereses se recalculan.'}</p>
 <Button type="button" loading={cargando} disabled={!valido} onClick={()=>void calcular()}>Calcular estimación</Button></>}
 {error&&<p role="alert" className="rounded-field border border-sky-200 bg-sky-50 p-3 text-sm text-sky-900">{error}</p>}
 {r&&<ComparacionPrepago operacion={operacion} r={r}/>}
 </div></Card>}
 {operacion.financiamiento&&<FlujoAmortizacionPortal operacion={operacion} r={adelanto?null:r} cantidad={cantidad}/>}
 <SeguimientoPrepago codigoVenta={operacion.codigoVenta} idVenta={operacion.idVenta} modo={modo} monto={monto} valido={valido} permitido={permitido&&!adelanto}/>
 </div>;
}

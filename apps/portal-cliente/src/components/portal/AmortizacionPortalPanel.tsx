import {useEffect,useRef,useState} from 'react';
import {CalculatorIcon} from 'lucide-react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {ApiError} from '../../lib/apiClient';
import {portalPrepago} from '../../lib/portalPrepago';
import {abonoValido,modalidades,montoSolicitud,puedeSolicitar} from '../../utils/prepago';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ModalidadPrepago,ProyeccionPrepago} from '../../types/portal-prepago';
import {ComparacionPrepago} from './ComparacionPrepago';
import {SeguimientoPrepago} from './SeguimientoPrepago';

export function AmortizacionPortalPanel({operacion}:{operacion:PortalCronogramaOperacion}) {
 const [modo,setModo]=useState<ModalidadPrepago>('REDUCIR_PLAZO');
 const [monto,setMonto]=useState('');
 const [r,setR]=useState<ProyeccionPrepago|null>(null);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(false);
 const req=useRef<AbortController|null>(null);
 const permitido=puedeSolicitar(operacion);
 useEffect(()=>()=>req.current?.abort(),[]);
 const valido=abonoValido(modo,monto);
 function limpiar(){req.current?.abort();setR(null);setError(null);setCargando(false);}
 async function calcular(){
  if(!permitido||!valido||cargando)return;
  limpiar();const c=new AbortController();req.current=c;setCargando(true);
  try{const p=await portalPrepago.proyectar(operacion.idVenta,modo,montoSolicitud(modo,monto),c.signal);
   if(!c.signal.aborted)setR(p);}
  catch(e){if(!c.signal.aborted)setError(e instanceof ApiError&&e.status===409?'Tu financiamiento requiere revisión de Finanzas antes de calcular una amortización. Puedes solicitar atención.':e instanceof Error?e.message:'No se pudo calcular.');}
  finally{if(!c.signal.aborted)setCargando(false);}
 }
 return <div className="space-y-4">
 {permitido&&<Card as="section"><CardHeader title="Amortiza tu financiamiento" description="Compara cómo cambiarían tus cuotas o plazo." icon={<CalculatorIcon className="h-5 w-5"/>}/>
 <div className="space-y-4 p-4 sm:p-5">
 <p className="rounded-field border border-warn-200 bg-warn-50 p-3 text-sm text-warn-700">Simulación informativa. No es una orden de depósito. La cotización definitiva y el pago anticipado aún no están habilitados.</p>
 <fieldset className="grid gap-2 sm:grid-cols-3"><legend className="mb-2 text-sm font-semibold text-ink-800">¿Qué deseas hacer?</legend>
 {(Object.keys(modalidades) as ModalidadPrepago[]).map(m=><label key={m} className={'flex cursor-pointer items-center gap-2 rounded-xl border p-3 text-sm '+(modo===m?'border-ink-800 bg-brass-50':'border-slateux-200')}>
 <input type="radio" name="modalidad-prepago" checked={modo===m} onChange={()=>{limpiar();setModo(m);}}/>{modalidades[m]}</label>)}</fieldset>
 {modo!=='LIQUIDACION_TOTAL'&&<label className="block text-sm font-semibold text-ink-800">Importe extraordinario a capital (S/)
 <input inputMode="decimal" value={monto} onChange={e=>{limpiar();setMonto(e.target.value);}} placeholder="0.00" className="mt-2 block w-full rounded-field border border-slateux-300 p-3 sm:max-w-xs"/></label>}
 <Button type="button" loading={cargando} disabled={!valido} onClick={()=>void calcular()}>Calcular estimación</Button>
 {error&&<p role="alert" className="rounded-field bg-warn-50 p-3 text-sm text-warn-700">{error}</p>}
 {r&&<ComparacionPrepago operacion={operacion} r={r}/>}
 </div></Card>}
 <SeguimientoPrepago codigoVenta={operacion.codigoVenta} idVenta={operacion.idVenta} modo={modo} monto={monto} valido={valido} permitido={permitido}/>
 </div>;
}

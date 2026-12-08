import {useEffect,useRef,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {portalPrepago} from '../../lib/portalPrepago';
import {portalFlujoPrepago,type EstadoFlujoPrepago,type CotizacionPrepago} from '../../lib/portalFlujoPrepago';
import {fechaLima,opcionesCuotas,cuotasFuturasCompletas} from '../../utils/cuotasPrepago';
import {cuotasComparables,modalidades,puedeSolicitar,cuotasPendientesRevision,totalesLiquidacion} from '../../utils/prepago';
import type {PortalOpcionCuota} from '../../types/portal-vouchers';
import {fechaDMY} from '../../utils/secuenciaCuotas';
import {formatCurrency} from '../../utils/format';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ModalidadPrepago,ProyeccionPrepago} from '../../types/portal-prepago';
import {ComparacionPrepago} from './ComparacionPrepago';
import {ComprobanteAmortizacion} from './ComprobanteAmortizacion';

type Props={operacion:PortalCronogramaOperacion;cuotasPago:PortalOpcionCuota[];modo:ModalidadPrepago;estado:EstadoFlujoPrepago;onBloqueoCambio:(v:boolean)=>void;onRegistrado:()=>void};
const abierta=(q:CotizacionPrepago)=>['CONFORME','EN_REVISION','OBSERVADA'].includes(q.estado)||(q.estado==='SIMULADA'&&q.vigenteHoy);
export function PagoCapitalForm({operacion,cuotasPago,modo,estado:datos,onBloqueoCambio,onRegistrado}:Props){
 const [cantidad,setCantidad]=useState(0),[r,setR]=useState<ProyeccionPrepago|null>(null),[error,setError]=useState<string|null>(null),[ocupado,setOcupado]=useState(false),[local,setLocal]=useState<CotizacionPrepago|null>(null);
 const req=useRef<AbortController|null>(null),solicitud=useRef<{clave:string;id:string}|null>(null),enCurso=useRef(false);
 useEffect(()=>()=>req.current?.abort(),[]);
 const enRevision=new Set(cuotasPago.filter(c=>c.enRevision).map(c=>c.idCuota));
 const futuras=cuotasFuturasCompletas(operacion.cuotas.filter(c=>!enRevision.has(c.idCuota)).map(c=>({numero:c.numero,vencimiento:c.fechaVencimiento,importe:c.montoCuota,capital:c.capital,saldo:c.saldoCuota,abonado:c.abonadoConfirmado,estado:c.estadoCalculado})),fechaLima());
 const salto=futuras.findIndex((c,i)=>i>0&&c.numero!==futuras[i-1].numero+1);
 const opciones=opcionesCuotas(salto<0?futuras:futuras.slice(0,salto),fechaLima(),false);
 const seleccion=opciones.find(o=>o.cantidad===cantidad),total=modo==='LIQUIDACION_TOTAL';
 const q=datos.items.find(abierta)??local;
 const pendientesRevision=cuotasPendientesRevision(operacion,cuotasPago);
 const comparables=r?cuotasComparables(operacion,r):null;
 const vigente=!!r&&!r.soloEstimacion&&!!cuotasComparables(operacion,r)&&(!total||!!(comparables&&totalesLiquidacion(comparables,r)))&&!pendientesRevision.length;
 const motivo=pendientesRevision.length?'Las cuotas '+pendientesRevision.join(', ')+' siguen en revisión. Espera su validación antes de registrar '+(total?'la liquidación.':'la amortización.') : datos.motivoBloqueo??(!datos.habilitado?'La política de pagos extraordinarios aún no está activa.':'La proyección requiere condiciones contractuales y saldo verificados.');

 useEffect(()=>{onBloqueoCambio(ocupado);},[ocupado,onBloqueoCambio]);
 async function simular(){
 if(enCurso.current||(!total&&!seleccion))return;req.current?.abort();const ctrl=new AbortController();req.current=ctrl;setOcupado(true);setError(null);setR(null);
 try{const p=await portalPrepago.proyectar(operacion.idVenta,modo,total?null:seleccion!.importe,ctrl.signal);if(!ctrl.signal.aborted)setR(p);}
 catch(e){if(!ctrl.signal.aborted){const mensaje=e instanceof Error?e.message:'No se pudo calcular el nuevo cronograma.';setError(mensaje.includes('Las condiciones financieras originales del contrato aún deben verificarse')?'Esta simulación no está disponible temporalmente mientras se validan las condiciones de su financiamiento.':mensaje);}}
 finally{if(!ctrl.signal.aborted)setOcupado(false);}
 }
 async function continuar(){
 if(enCurso.current||ocupado||!datos.habilitado||pendientesRevision.length)return;enCurso.current=true;setOcupado(true);setError(null);
 try{
 let c=q;
 if(!c){if(!r||!vigente)return;const clave=JSON.stringify([r.idPlan,r.modalidad,r.fechaCorte,r.montoReferencialDeposito,cantidad]);if(solicitud.current?.clave!==clave)solicitud.current={clave,id:crypto.randomUUID()};
 c=await portalFlujoPrepago.cotizar(solicitud.current.id,r,total?null:cantidad);setLocal(c);}
 if(c.estado==='SIMULADA'){const cuotas=cuotasComparables(operacion,c.simulacion);if(!cuotas||(total&&!totalesLiquidacion(cuotas,c.simulacion)))throw new Error('El cronograma cambió; vuelve a simular.');const confirmada=await portalFlujoPrepago.conformar(c);setLocal({...confirmada,evidencia:null,aplicada:false,rectificada:false});}
 }catch(e){setError(e instanceof Error?e.message:'No se pudo continuar al comprobante.');}
 finally{enCurso.current=false;setOcupado(false);}
 }
 const activa=local?.estado==='CONFORME'&&q?.estado==='SIMULADA'?local:q;
 const evidencia=activa?.evidencia;
 const carga=activa&&['CONFORME','OBSERVADA'].includes(activa.estado)&&(!evidencia||['OBSERVADA','PREPARADA','EXPIRADA'].includes(evidencia.estado));
 if(activa&&activa.modalidad!==modo)return <Card className="p-4"><p className="text-sm">Ya tienes un pago extraordinario abierto ({modalidades[activa.modalidad]}). Vuelve a elegir esa modalidad para continuarlo.</p></Card>;
 return <div className="space-y-4">
 <Card as="section"><CardHeader title={total?'Calcula tu liquidación':'Simula tu amortización'} description={total?"Conoce el capital restante y el ahorro de intereses.":"Consulta el importe y el nuevo cronograma antes de pagar."}/>
 <div className="space-y-4 p-4 sm:p-5">
 {!activa&&<><p className="text-sm text-slateux-600">{total?'Calculamos el importe para cancelar tu financiamiento.':'Elige un importe de referencia para reducir el capital de tu financiamiento. Tu próxima cuota no se cancela por esta operación.'}</p>
 {!total&&<label className="block text-sm font-semibold">Importe equivalente para abonar a capital<select disabled={ocupado} className="mt-1 block w-full rounded-field border border-slateux-300 p-3" value={cantidad} onChange={e=>{setCantidad(Number(e.target.value));setR(null);setError(null);}}><option value={0}>Seleccionar importe equivalente</option>{opciones.map(o=><option key={o.cantidad} value={o.cantidad}>Equivalente a {o.cantidad} {o.cantidad===1?'cuota':'cuotas'} · {formatCurrency(o.importe)}</option>)}</select></label>}
 {pendientesRevision.length>0&&!r&&<p className="rounded-lg bg-slateux-50 p-3 text-sm text-slateux-600">{motivo}</p>}
 {seleccion&&!total&&<div className="rounded-xl border border-slateux-200 p-3"><p className="text-sm font-semibold">Importes utilizados únicamente como referencia</p><div className="mt-2 flex flex-wrap gap-2">{operacion.cuotas.filter(c=>seleccion.numeros.includes(c.numero)).map(c=><div key={c.idCuota} className="rounded-lg bg-brass-50 p-2 text-xs"><strong>Cuota {c.numero}</strong><p>{fechaDMY(c.fechaVencimiento)} · {formatCurrency(c.montoCuota)}</p></div>)}</div><p className="mt-2 text-xs text-slateux-600">No se cancelarán estas mensualidades individualmente. El dinero reduce el capital y el sistema recalcula las obligaciones restantes.</p></div>}
 <Button loading={ocupado} disabled={!puedeSolicitar(operacion)||(!total&&!seleccion)} onClick={()=>void simular()}>{total?'Calcular importe':'Comparar cronogramas'}</Button>
 {r&&<ComparacionPrepago operacion={operacion} r={r}/>}
 {r&&<div className="space-y-2 border-t border-slateux-200 pt-4"><Button className="w-full" loading={ocupado} disabled={!datos.habilitado||!vigente} onClick={()=>void continuar()}>{total?'Continuar con la liquidación':'Continuar al pago'} · {formatCurrency(r.montoReferencialDeposito)}</Button>
 {(!vigente||!datos.habilitado)&&<p className="text-sm text-slateux-600">{motivo}</p>}
 <Button variant="ghost" disabled={ocupado} onClick={()=>{setR(null);setError(null);}}>{total?'Volver a calcular':'Modificar simulación'}</Button></div>}</>}
 {activa&&<>{activa.codigoSolicitud&&<p className="text-xs text-slateux-600">Operación: <strong>{activa.codigoSolicitud}</strong></p>}<p className="text-sm">Importe: <strong>{formatCurrency(activa.montoCotizado)}</strong> · {activa.fechaCorte}</p>
 {activa.estado==='SIMULADA'&&<><ComparacionPrepago operacion={operacion} r={activa.simulacion}/><Button loading={ocupado} disabled={!datos.habilitado||!!pendientesRevision.length||!activa.vigenteHoy||!cuotasComparables(operacion,activa.simulacion)} onClick={()=>void continuar()}>Continuar al pago</Button><Button variant="ghost" disabled={ocupado||!datos.habilitado} onClick={()=>{setOcupado(true);void portalFlujoPrepago.cancelar(activa.idSolicitud).then(()=>{setLocal(null);solicitud.current=null;onRegistrado();}).catch(e=>setError(e.message)).finally(()=>setOcupado(false));}}>Cambiar simulación</Button></>}
 {evidencia?.estado==='RECIBIDA'&&<p className="rounded-field bg-warn-50 p-3 text-sm text-warn-700">Comprobante recibido. Finanzas revisará el pago; no necesitas enviar otra solicitud.</p>}
 {evidencia?.estado==='VERIFICADA'&&<p className="text-sm">Comprobante verificado, pendiente de aplicación.</p>}
 {evidencia?.mensaje&&<p className="rounded-field bg-warn-50 p-3 text-sm">{evidencia.mensaje}</p>}</>}
 {!datos.habilitado&&!r&&!pendientesRevision.length&&<p className="rounded-field bg-slateux-50 p-3 text-sm text-slateux-600">{motivo}</p>}

 {error&&<p role="alert" className="rounded-field border border-slateux-200 bg-slateux-50 p-3 text-sm text-ink-800"><strong>Por ahora no podemos calcular tu nuevo cronograma.</strong><br/>{error}</p>}
 </div></Card>
 {datos.habilitado&&!pendientesRevision.length&&carga&&<ComprobanteAmortizacion key={activa.idSolicitud+'-'+(evidencia?.idCarga??'nueva')+'-'+(evidencia?.estado??'')} q={activa} metodos={datos.metodos} onBloqueoCambio={onBloqueoCambio} onCambio={()=>{setLocal(null);setR(null);onRegistrado();}}/>}
 </div>;
}

import {useEffect,useRef,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {Select,FieldLabel} from '../ui/Field';
import {Alert} from '../ui/Feedback';
import {Table,TH,TD,TR} from '../ui/Table';
import {useAuth} from '../../contexts/AuthContext';
import {prepagoBackend} from '../../services/prepagoBackend';
import {modalidadesPrepago,type ModalidadPrepago,type ProyeccionPrepago,type CuotaProyectada,type ResumenPrepago} from '../../types/prepago';
import {crmBackend} from '../../services/crmBackend';
import {fechaLima,opcionesCuotas,type CuotaReferenciaPrepago,type OpcionCuotasPrepago} from '../../utils/cuotasPrepago';

const dinero=(n:number,moneda:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda}).format(n);
function Cronograma({titulo,cuotas,moneda}:{titulo:string;cuotas:CuotaProyectada[];moneda:string}) {
 return <Card><CardHeader title={titulo}/>{cuotas.length===0?<p className="p-4 text-sm text-brand-500">Sin cuotas futuras.</p>:
 <Table head={<><TH>N°</TH><TH>Vencimiento</TH><TH align="right">Capital</TH><TH align="right">Interés</TH><TH align="right">Importe</TH></>}>
 {cuotas.map(q=><TR key={q.numero}><TD>{q.numero}</TD><TD>{q.vencimiento}</TD><TD align="right">{dinero(q.capital,moneda)}</TD>
 <TD align="right">{dinero(q.interes,moneda)}</TD><TD align="right">{dinero(q.importe,moneda)}</TD></TR>)}</Table>}</Card>;
}
function Comparacion({r}:{r:ProyeccionPrepago}) {
 const valores=[['Capital anterior',r.capitalAntes],['Capital amortizado',r.capitalExtraordinario],['Capital restante',r.capitalDespues],
 ['Interés devengado',r.interesDevengado],['Importe referencial',r.montoReferencialDeposito],['Ahorro estimado',r.ahorroEstimado]] as const;
 return <div className="space-y-3">
 <Alert title={'Estimación al '+r.fechaCorte+' · V'+r.version}>{r.advertencia}</Alert>
 <div className="grid gap-3 sm:grid-cols-3">{valores.map(([label,n])=><Card key={label} className="p-3"><p className="text-xs text-brand-500">{label}</p>
 <p className="mt-1 font-bold text-brand-900">{dinero(n,r.moneda)}</p></Card>)}</div>
 <Card className="p-4"><Table head={<><TH>Concepto</TH><TH>Actual</TH><TH>Propuesto</TH></>}>
 <TR><TD>Cuotas pendientes</TD><TD>{r.cantidadCuotasOriginales}</TD><TD>{r.cantidadCuotas}</TD></TR>
 <TR><TD>Cuota de referencia</TD><TD>{dinero(r.cuotaOriginalReferencia,r.moneda)}</TD><TD>{dinero(r.cuotaReferencia,r.moneda)}</TD></TR>
 <TR><TD>Interés futuro desde el corte</TD><TD>{dinero(r.interesFuturoOriginal,r.moneda)}</TD><TD>{dinero(r.interesFuturoNuevo,r.moneda)}</TD></TR>
 </Table><p className="mt-2 text-xs text-brand-500">El interés del cronograma original incluye el período en curso; la comparación de interés futuro descuenta el devengo hasta el corte. La última cuota puede variar.</p></Card>
 <Cronograma titulo="Cronograma pendiente actual" cuotas={r.cuotasOriginales} moneda={r.moneda}/>
 <Cronograma titulo="Propuesta de cronograma" cuotas={r.cuotas} moneda={r.moneda}/>
 </div>;
}
type Props={idVenta:number;resumen?:ResumenPrepago;sinCondiciones?:boolean};
function cuotasResumen(r:ResumenPrepago):CuotaReferenciaPrepago[] {
 return r.cuotas.map(c=>({numero:c.numero,vencimiento:c.vencimiento,importe:c.importe,capital:c.capital,
  saldo:c.saldoExigible,abonado:c.abonadoConfirmado,estado:c.estadoRegistrado}));
}
function useCuotas(idVenta:number,abierto:boolean,resumen?:ResumenPrepago) {
 const [cuotas,setCuotas]=useState<CuotaReferenciaPrepago[]>([]);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(false);
 useEffect(()=>{
  if(!abierto)return;
  let vivo=true;setError(null);setCuotas([]);
  if(resumen){setCuotas(cuotasResumen(resumen));setCargando(false);return;}
  setCargando(true);
  void crmBackend.obtenerCronogramaVenta(idVenta).then(r=>{
   if(!vivo)return;
   if(r.tipoCronograma!=='REGISTRADO'||r.fuenteEstados!=='APLICACIONES_CONFIRMADAS')throw new Error('No hay un cronograma oficial con saldos confirmados.');
   setCuotas(r.items.map(c=>({numero:c.numero,vencimiento:c.fechaVencimiento,importe:c.cuota,capital:c.capital,
    saldo:c.saldoCuota??NaN,abonado:c.abonadoConfirmado??NaN,estado:c.estadoCalculado??c.estado})));
  }).catch(e=>{if(vivo)setError(e instanceof Error?e.message:'No se pudo consultar el cronograma.');})
   .finally(()=>{if(vivo)setCargando(false);});
  return()=>{vivo=false;};
 },[idVenta,abierto,resumen]);
 return {cuotas,error,cargando};
}
function SelectorCuotas({opciones,cantidad,onChange,adelanto}:{opciones:OpcionCuotasPrepago[];cantidad:number;onChange:(n:number)=>void;adelanto:boolean}) {
 const seleccion=opciones.find(o=>o.cantidad===cantidad);
 return <div><FieldLabel>{adelanto?'Cuotas a adelantar':'Cuotas equivalentes a amortizar'}</FieldLabel>
 <Select aria-label="Cantidad de cuotas" value={seleccion?cantidad:0} onChange={e=>onChange(Number(e.target.value))}>
 <option value={0}>Seleccionar cantidad</option>
 {opciones.map(o=><option key={o.cantidad} value={o.cantidad}>{o.cantidad} {o.cantidad===1?'cuota':'cuotas'} · {dinero(o.importe,'PEN')}</option>)}</Select>
 {seleccion&&<p className="mt-2 text-xs text-brand-600">{(seleccion.cantidad===1?'Cuota ':'Cuotas ')+seleccion.numeros.join(', ')} · {adelanto?'Total de cuotas':'Capital referencial'}: <strong>{dinero(seleccion.importe,'PEN')}</strong></p>}</div>;
}
export function SimuladorPrepago(props:Props) {
 const {can}=useAuth();
 if(!can('finance.view')&&!can('sales.view'))return null;
 return <Formulario key={props.idVenta} {...props}/>;
}
function Formulario({idVenta,resumen,sinCondiciones}:Props) {
 const [abierto,setAbierto]=useState(false);
 const [modo,setModo]=useState<ModalidadPrepago|'ADELANTO'>('REDUCIR_PLAZO');
 const [cantidad,setCantidad]=useState(0);
 const [resultado,setResultado]=useState<ProyeccionPrepago|null>(null);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(false);
 const peticion=useRef<AbortController|null>(null);
 const lectura=useCuotas(idVenta,abierto,resumen);
 const adelanto=modo==='ADELANTO';
 const opciones=opcionesCuotas(lectura.cuotas,fechaLima(),adelanto);
 const seleccion=opciones.find(o=>o.cantidad===cantidad);
 const valido=modo==='LIQUIDACION_TOTAL'||!!seleccion;
 useEffect(()=>()=>peticion.current?.abort(),[]);
 function limpiar(){peticion.current?.abort();setResultado(null);setError(null);setCargando(false);}
 async function consultar(){
  if(modo==='ADELANTO'||cargando||!valido)return;
  limpiar();const controller=new AbortController();peticion.current=controller;setCargando(true);
  try{const r=await prepagoBackend.proyectar(idVenta,modo,modo==='LIQUIDACION_TOTAL'?null:seleccion!.importe,controller.signal);
    if(!controller.signal.aborted)setResultado(r);}
  catch(e){if(!controller.signal.aborted)setError(e instanceof Error?e.message:'No se pudo proyectar.');}
  finally{if(!controller.signal.aborted)setCargando(false);}
 }
 return <Card><CardHeader title="Simulador de amortización anticipada" description="Selecciona cuotas del cronograma vigente."
 actions={<Button aria-expanded={abierto} onClick={()=>{limpiar();setCantidad(0);setAbierto(v=>!v);}}>{abierto?'Cerrar':'Simular'}</Button>}/>
 {abierto&&<div className="space-y-4 p-4">
 <Alert tone="info" title="Simulación informativa">Esta proyección es referencial. No registra dinero ni genera un cronograma oficial.</Alert>
 <div className="grid gap-3 sm:grid-cols-2"><div><FieldLabel>Tipo de operación</FieldLabel><Select aria-label="Modalidad" value={modo}
 onChange={e=>{limpiar();setCantidad(0);setModo(e.target.value as ModalidadPrepago|'ADELANTO');}}><option value="ADELANTO">Adelantar cuotas</option>{Object.entries(modalidadesPrepago).map(([v,l])=><option key={v} value={v}>{l}</option>)}</Select></div>
 {modo!=='LIQUIDACION_TOTAL'&&<SelectorCuotas opciones={opciones} cantidad={cantidad} adelanto={adelanto} onChange={n=>{limpiar();setCantidad(n);}}/>}</div>
 {lectura.cargando&&<p role="status" className="text-sm text-brand-500">Consultando cuotas vigentes…</p>}
 {lectura.error&&<Alert tone="info" title="No se pudieron consultar las cuotas">{lectura.error}</Alert>}
 {!lectura.cargando&&!lectura.error&&modo!=='LIQUIDACION_TOTAL'&&!opciones.length&&<Alert tone="info" title="Sin cuotas disponibles">No hay cuotas futuras completas para esta modalidad. Revisa el cronograma o consulta la liquidación total.</Alert>}
 {adelanto?<Alert tone="info" title="Adelanto de cuotas">Paga cuotas futuras por sus importes pactados, sin recalcular intereses ni modificar el cronograma. {seleccion&&'Registra los comprobantes de las cuotas seleccionadas en Finanzas → Cuotas.'}</Alert>:
 <><p className="text-xs text-brand-500">{modo==='LIQUIDACION_TOTAL'?'El sistema calcula el importe total al corte.':'El importe de las cuotas seleccionadas se usa como referencia de abono a capital. No significa que esas cuotas queden pagadas; el nuevo plazo y el interés se recalculan.'}</p>
 <Button variant="primary" disabled={cargando||!valido} onClick={()=>void consultar()}>{cargando?'Calculando…':'Calcular propuesta'}</Button></>}
 {error&&<Alert tone="info" title="No es posible simular esta operación todavía">{error}
 {resumen&&resumen.inicialPorConciliar>0&&<p className="mt-1">Inicial por acreditar: {dinero(resumen.inicialPorConciliar,'PEN')}.</p>}
 {sinCondiciones&&<p className="mt-1">Falta verificar las condiciones financieras originales del contrato.</p>}</Alert>}
 {resultado&&<Comparacion r={resultado}/>}</div>}</Card>;
}

import {useEffect,useRef,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select,FieldLabel} from '../ui/Field';
import {Alert} from '../ui/Feedback';
import {Table,TH,TD,TR} from '../ui/Table';
import {useAuth} from '../../contexts/AuthContext';
import {prepagoBackend} from '../../services/prepagoBackend';
import {abonoValido,modalidadesPrepago,type ModalidadPrepago,type ProyeccionPrepago,type CuotaProyectada} from '../../types/prepago';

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
export function SimuladorPrepago({idVenta}:{idVenta:number}) {
 const {can}=useAuth();
 if(!can('finance.view')&&!can('sales.view'))return null;
 return <Formulario key={idVenta} idVenta={idVenta}/>;
}
function Formulario({idVenta}:{idVenta:number}) {
 const [abierto,setAbierto]=useState(false);
 const [modo,setModo]=useState<ModalidadPrepago>('REDUCIR_PLAZO');
 const [monto,setMonto]=useState('');
 const [resultado,setResultado]=useState<ProyeccionPrepago|null>(null);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(false);
 const peticion=useRef<AbortController|null>(null);
 useEffect(()=>()=>peticion.current?.abort(),[]);
 function limpiar(){peticion.current?.abort();setResultado(null);setError(null);setCargando(false);}
 async function consultar(){
  if(cargando||!abonoValido(modo,monto))return;
  limpiar();const controller=new AbortController();peticion.current=controller;setCargando(true);
  try{const r=await prepagoBackend.proyectar(idVenta,modo,modo==='LIQUIDACION_TOTAL'?null:Number(monto),controller.signal);
    if(!controller.signal.aborted)setResultado(r);}
  catch(e){if(!controller.signal.aborted)setError(e instanceof Error?e.message:'No se pudo proyectar.');}
  finally{if(!controller.signal.aborted)setCargando(false);}
 }
 return <Card><CardHeader title="Simulador de amortización anticipada" description="Estimación informativa con condiciones registradas."
 actions={<Button aria-expanded={abierto} onClick={()=>{limpiar();setAbierto(v=>!v);}}>{abierto?'Cerrar':'Simular'}</Button>}/>
 {abierto&&<div className="space-y-4 p-4">
 <Alert tone="warning" title="No es una cotización vinculante">No registra dinero ni genera un cronograma oficial. La política de devengo requiere aprobación.</Alert>
 <div className="grid gap-3 sm:grid-cols-2"><div><FieldLabel>Modalidad</FieldLabel><Select aria-label="Modalidad" value={modo}
 onChange={e=>{limpiar();setModo(e.target.value as ModalidadPrepago);}}>{Object.entries(modalidadesPrepago).map(([v,l])=><option key={v} value={v}>{l}</option>)}</Select></div>
 {modo!=='LIQUIDACION_TOTAL'&&<div><FieldLabel>Abono extraordinario a capital</FieldLabel><Input aria-label="Abono extraordinario a capital" inputMode="decimal" value={monto}
 onChange={e=>{limpiar();setMonto(e.target.value);}} placeholder="0.00"/></div>}</div>
 <Button variant="primary" disabled={cargando||!abonoValido(modo,monto)} onClick={()=>void consultar()}>{cargando?'Calculando…':'Calcular propuesta'}</Button>
 {error&&<Alert tone="warning" title="No se puede proyectar">{error}</Alert>}
 {resultado&&<Comparacion r={resultado}/>}</div>}</Card>;
}

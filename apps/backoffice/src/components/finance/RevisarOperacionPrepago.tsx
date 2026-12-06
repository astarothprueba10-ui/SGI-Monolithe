import {useEffect,useRef,useState} from 'react';
import {Button} from '../ui/Button';
import {Alert} from '../ui/Feedback';
import {Select,FieldLabel} from '../ui/Field';
import {crmBackend,type CrmCuentasVenta} from '../../services/crmBackend';
import {prepagoBackend} from '../../services/prepagoBackend';
import {importePrepago,type OperacionPrepago} from '../../types/prepago';

export function RevisarOperacionPrepago({a,onCambio}:{a:OperacionPrepago;onCambio:()=>void}){
 const [decision,setDecision]=useState(''),[mensaje,setMensaje]=useState(''),[confirmado,setConfirmado]=useState(false);
 const [cuentas,setCuentas]=useState<CrmCuentasVenta|null>(null),[cuenta,setCuenta]=useState('');
 const [fecha,setFecha]=useState(a.fechaDeclarada),[numero,setNumero]=useState(a.numeroOperacion),[monto,setMonto]=useState(String(a.montoDeclarado));
 const [ocupado,setOcupado]=useState(false),[error,setError]=useState<string|null>(null);
 const enCurso=useRef(false);
 useEffect(()=>{let vivo=true;void crmBackend.cuentasReceptorasVenta().then(x=>{if(vivo)setCuentas(x);}).catch(e=>{if(vivo)setError(e instanceof Error?e.message:'No se pudieron consultar cuentas.');});return()=>{vivo=false;};},[]);
 const tipo=['TRANSFERENCIA','DEPOSITO'].includes(a.codigoMetodo)?'BANCO':a.codigoMetodo==='YAPE_PLIN'?'BILLETERA_DIGITAL':null;
 const compatibles=(cuentas?.cuentas??[]).filter(x=>tipo!==null&&x.tipo===tipo&&x.moneda==='PEN');
 const aprobar=decision==='APROBAR';
 const valido=!!decision&&(aprobar?confirmado&&compatibles.some(x=>x.idCuenta===Number(cuenta))&&!!fecha&&!!numero.trim()&&/^\d{1,12}(\.\d{1,2})?$/.test(monto)&&Number(monto)>0:!!mensaje.trim());
 async function guardar(){if(!valido||enCurso.current)return;enCurso.current=true;setOcupado(true);setError(null);try{
 await prepagoBackend.revisarOperacion({idCarga:a.idCarga,decision,mensaje:mensaje.trim()||null,idCuenta:aprobar?Number(cuenta):null,fechaOperacion:aprobar?fecha:null,numeroOperacion:aprobar?numero.trim():null,monto:aprobar?Number(monto):null});onCambio();
 }catch(e){setError(e instanceof Error?e.message:'No se confirmó la revisión.');}finally{setOcupado(false);enCurso.current=false;}}
 const campo='mt-1 block w-full rounded-md border border-brand-200 p-2 text-sm';
 return <div className="space-y-3 border-t border-brand-100 pt-4"><FieldLabel>Decisión financiera</FieldLabel>
 <Select value={decision} disabled={ocupado} onChange={e=>{setDecision(e.target.value);setConfirmado(false);}}><option value="">Seleccionar decisión</option><option value="APROBAR">Aprobar y aplicar</option><option value="OBSERVAR">Observar</option><option value="RECHAZAR">Rechazar definitivamente</option></Select>
 {aprobar&&<><Alert tone="info" title="Verificación bancaria">El importe cotizado es {importePrepago(a.montoCotizado)}. Si el recálculo o los controles no coinciden, se revierte toda la operación.</Alert>
 <div className="grid gap-3 sm:grid-cols-2"><label className="text-sm">Cuenta receptora<Select value={cuenta} onChange={e=>setCuenta(e.target.value)} disabled={ocupado}><option value="">Seleccionar</option>{compatibles.map(x=><option key={x.idCuenta} value={x.idCuenta}>{x.nombre}</option>)}</Select></label>
 <label className="text-sm">Fecha real<input type="date" className={campo} value={fecha} onChange={e=>setFecha(e.target.value)} disabled={ocupado}/></label>
 <label className="text-sm">Número verificado<input className={campo} maxLength={100} value={numero} onChange={e=>setNumero(e.target.value)} disabled={ocupado}/></label>
 <label className="text-sm">Importe verificado<input className={campo} inputMode="decimal" value={monto} onChange={e=>setMonto(e.target.value)} disabled={ocupado}/></label></div>
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} disabled={ocupado}/>Confirmo que revisé el comprobante y concilié el dinero real en la cuenta receptora.</label></>}
 <label className="block text-sm">Motivo {!aprobar&&'(obligatorio)'}<textarea rows={3} maxLength={500} className={campo} value={mensaje} onChange={e=>setMensaje(e.target.value)} disabled={ocupado}/></label>
 {error&&<Alert tone="danger" title="No se completó la revisión">{error}</Alert>}
 <Button variant="primary" disabled={!valido||ocupado} onClick={()=>void guardar()}>{ocupado?'Procesando…':aprobar?'Confirmar y aplicar amortización':'Guardar decisión'}</Button></div>;
}

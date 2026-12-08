import {useRef,useState} from 'react';
import {Button} from '../ui/Button';
import {Alert} from '../ui/Feedback';
import {Select,FieldLabel} from '../ui/Field';
import {prepagoBackend} from '../../services/prepagoBackend';
import {importePrepago,type OperacionPrepago} from '../../types/prepago';

export function RevisarOperacionPrepago({a,onCambio}:{a:OperacionPrepago;onCambio:()=>void}){
 const [decision,setDecision]=useState(''),[mensaje,setMensaje]=useState(''),[confirmado,setConfirmado]=useState(false);
 const cuenta=a.idCuentaDeclarada,fecha=a.fechaDeclarada,numero=a.numeroOperacion,monto=a.montoDeclarado.toFixed(2);
 const [ocupado,setOcupado]=useState(false),[error,setError]=useState<string|null>(null);
 const enCurso=useRef(false);
 const aprobar=decision==='APROBAR';
 const valido=!!decision&&(aprobar?confirmado&&cuenta!=null&&a.montoDeclarado===a.montoCotizado&&!!fecha&&!!numero.trim()&&/^\d{1,12}(\.\d{1,2})?$/.test(monto)&&Number(monto)>0:!!mensaje.trim());
 async function guardar(){if(!valido||enCurso.current)return;enCurso.current=true;setOcupado(true);setError(null);try{
 await prepagoBackend.revisarOperacion({idCarga:a.idCarga,decision,mensaje:mensaje.trim()||null,idCuenta:aprobar?(cuenta??null):null,fechaOperacion:aprobar?fecha:null,numeroOperacion:aprobar?numero.trim():null,monto:aprobar?Number(monto):null});onCambio();
 }catch(e){setError(e instanceof Error?e.message:'No se confirmó la revisión.');}finally{setOcupado(false);enCurso.current=false;}}
 const campo='mt-1 block h-10 w-full rounded-md border border-brand-200 px-3 text-sm bg-slate-50';
 return <div className="space-y-3 border-t border-brand-100 pt-4"><FieldLabel>Decisión financiera</FieldLabel>
 <Select value={decision} disabled={ocupado} onChange={e=>{setDecision(e.target.value);setConfirmado(false);}}><option value="">Seleccionar decisión</option><option value="APROBAR">Aprobar y aplicar</option><option value="OBSERVAR">Solicitar subsanación</option><option value="RECHAZAR">Rechazar definitivamente</option></Select>
 {aprobar&&<><Alert tone="info" title="Verificación bancaria">El importe cotizado es {importePrepago(a.montoCotizado)}. Verifica que el dinero ingresó a la cuenta declarada y que los datos coinciden. Si hay diferencias, solicita subsanación; no modifiques los datos.</Alert>
 <div className="grid gap-3 sm:grid-cols-2"><label className="text-sm">Cuenta receptora<input className={campo} value={a.cuentaReceptora??'Sin cuenta declarada'} readOnly /></label>
 <label className="text-sm">Fecha real<input type="date" className={campo} value={fecha} readOnly/></label>
 <label className="text-sm">Número verificado<input className={campo} maxLength={100} value={numero} readOnly/></label>
 <label className="text-sm">Importe verificado<input className={campo} inputMode="decimal" value={monto} readOnly/></label></div>
 {(!cuenta||a.montoDeclarado!==a.montoCotizado)&&<Alert tone="danger" title="Requiere subsanación">La cuenta o el importe declarado no permiten aprobar este comprobante.</Alert>}
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} disabled={ocupado}/>Confirmo que revisé el comprobante y concilié el dinero real en la cuenta receptora.</label></>}
 <label className="block text-sm">Motivo {!aprobar&&'(obligatorio)'}<textarea rows={3} maxLength={500} className="mt-1 block w-full rounded-md border border-brand-200 p-2 text-sm" value={mensaje} onChange={e=>setMensaje(e.target.value)} disabled={ocupado}/></label>
 {error&&<Alert tone="danger" title="No se completó la revisión">{error}</Alert>}
 <Button variant="primary" disabled={!valido||ocupado} onClick={()=>void guardar()}>{ocupado?'Procesando…':aprobar?'Confirmar y aplicar amortización':'Guardar decisión'}</Button></div>;
}

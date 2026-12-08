import { useState } from 'react';
import { toast } from 'sonner';
import { Modal } from '../ui/Modal';
import { Button } from '../ui/Button';
import { Select,FieldLabel } from '../ui/Field';
import { Alert } from '../ui/Feedback';
import { ApiError } from '../../lib/apiClient';
import { prepagoBackend } from '../../services/prepagoBackend';
import { estadosAtencion,transicionesAtencion,revisionValida,modalidadesPrepago,importePrepago,type AtencionPrepago,type EstadoRevision } from '../../types/prepago';

export function RevisarAtencionPrepago({item,onClose,onCambio}:{item:AtencionPrepago;onClose:()=>void;onCambio:()=>void}) {
  const opciones=transicionesAtencion(item.estado);
  const [estado,setEstado]=useState<EstadoRevision>(opciones[0]??'EN_REVISION');
  const [mensaje,setMensaje]=useState('');
  const [guardando,setGuardando]=useState(false);
  const [error,setError]=useState<string|null>(null);
  async function guardar() {
    if(guardando||!opciones.includes(estado)||!revisionValida(estado,mensaje))return;
    setGuardando(true);setError(null);
    try {
      await prepagoBackend.revisar(item.idSolicitud,item.versionRevision,estado,mensaje);
      toast.success('Atención actualizada');onCambio();onClose();
    } catch(e) {
      if(e instanceof ApiError&&e.status===409){onCambio();setError('La solicitud cambió. Cierra y vuelve a abrir la revisión.');}
      else setError(e instanceof Error?e.message:'No se pudo actualizar.');
    } finally {setGuardando(false);}
  }
  return <Modal open onClose={()=>{if(!guardando)onClose();}} title={'Revisar atención · '+item.codigoVenta}
    description="Actualiza el seguimiento, no autoriza depósitos ni aplica dinero."
    footer={<><Button disabled={guardando} onClick={onClose}>Cerrar</Button><Button variant="primary"
      disabled={guardando||!opciones.includes(estado)||!revisionValida(estado,mensaje)} onClick={()=>void guardar()}>{guardando?'Guardando…':'Guardar revisión'}</Button></>}>
    <div className="space-y-4">
      <div className="rounded-lg border border-brand-100 p-3 text-sm"><p><strong>{modalidadesPrepago[item.modalidad]}</strong></p><p>Importe referencial: {importePrepago(item.montoReferencial)}</p>{!item.planVigente&&<p>El plan de la consulta ya no está vigente.</p>}</div>
      <Alert tone="info" title="Consulta informativa">Atender una consulta no confirma un pago ni cambia el cronograma.</Alert>
      {error&&<Alert tone="danger" title="No se guardó">{error}</Alert>}
      <div><FieldLabel htmlFor="prepago-estado">Nuevo estado</FieldLabel><Select id="prepago-estado" value={estado}
        disabled={guardando} onChange={e=>setEstado(e.target.value as EstadoRevision)}>
        {opciones.map(v=><option key={v} value={v}>{estadosAtencion[v]}</option>)}</Select></div>
      <div><FieldLabel htmlFor="prepago-mensaje">Mensaje al cliente {estado==='EN_REVISION'?'(opcional)':'(obligatorio)'}</FieldLabel>
        <textarea id="prepago-mensaje" rows={4} maxLength={500} disabled={guardando} value={mensaje}
          onChange={e=>setMensaje(e.target.value)} className="w-full rounded-md border border-brand-200 p-3 text-sm text-brand-800"/>
        <p className="text-right text-xs text-brand-500">{mensaje.length}/500</p></div>
    </div>
  </Modal>;
}

import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { FileText, RefreshCw, UploadCloud, ExternalLink, Trash2 } from 'lucide-react';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Select } from '../ui/Field';
import { Modal } from '../ui/Modal';
import { anulacionesBackend, type EvidenciaLegal, type TipoDocumentoLegal } from '../../services/anulacionesBackend';

const TITULOS: Record<TipoDocumentoLegal, string> = {
  INFORME_LEGAL: 'Informe legal',
  ACUERDO_RESOLUCION: 'Acuerdo de resolución',
  CARTA_NOTARIAL: 'Carta notarial',
  OTRO_SUSTENTO: 'Otro sustento',
  SUSTENTO_CIERRE:'Sustento jurídico de cierre',
  COMPROBANTE_DEVOLUCION:'Comprobante real de devolución'
};

export function ExpedienteLegalPanel({
  idSolicitud, puedeCargar, onEvidencias, tiposCarga, bloqueado=false, sustentoComercial=false, requisitoActual, revisionExterna=0, modo='general', onCambio, onMutacion
}: {
  idSolicitud: number;
  puedeCargar: boolean;
  onEvidencias?: (items: EvidenciaLegal[]) => void;
  bloqueado?: boolean;
  tiposCarga?:TipoDocumentoLegal[];
  sustentoComercial?:boolean;
  revisionExterna?:number;
  modo?:'general'|'sustento'|'voucher';
  onCambio?:()=>void;
  onMutacion?:(activo:boolean)=>void;
  requisitoActual?:{tipo:TipoDocumentoLegal;idsValidos:number[];descripcion:string};
}) {
  const tituloTipo=(t:TipoDocumentoLegal)=>t==='SUSTENTO_CIERRE'&&sustentoComercial?'Sustento de cierre comercial':TITULOS[t];
  const [items, setItems] = useState<EvidenciaLegal[]>([]);
  const visibles=items.filter(d=>modo==='voucher'?d.tipoDocumento==='COMPROBANTE_DEVOLUCION':modo==='sustento'?d.tipoDocumento!=='COMPROBANTE_DEVOLUCION':true);
  const voucherRegistrado=modo==='voucher'&&visibles.some(d=>d.archivoDisponible&&!d.eliminacionPendiente);
  const [revision, setRevision] = useState(0);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [tipo, setTipo] = useState<TipoDocumentoLegal>(tiposCarga?.[0]??'INFORME_LEGAL');
  useEffect(()=>{if(tiposCarga?.length&&!tiposCarga.includes(tipo))setTipo(tiposCarga[0]);},[tiposCarga,tipo]);
  const [archivo, setArchivo] = useState<File | null>(null);
  const [subiendo, setSubiendo] = useState(false);
  const [borrando,setBorrando]=useState<number|null>(null);
  const [porEliminar,setPorEliminar]=useState<EvidenciaLegal|null>(null);
  const [abriendo, setAbriendo] = useState<number | null>(null);

  useEffect(() => {
    let vigente = true;
    setCargando(true);
    onEvidencias?.([]);
    setError(null);
    anulacionesBackend.evidencias(idSolicitud)
      .then((r) => {
        if (vigente) {
          if (r.idSolicitud !== idSolicitud || !Array.isArray(r.items)) {
            throw new Error('Respuesta de expediente inconsistente.');
          }
          setItems(r.items);
          onEvidencias?.(r.items);
        }
      })
      .catch((err: unknown) => {
        if (vigente) setError(err instanceof Error ? err.message : 'Error consultando documentos.');
      })
      .finally(() => { if (vigente) setCargando(false); });
    return () => { vigente = false; };
  }, [idSolicitud, revision, revisionExterna, onEvidencias]);

  const subir = async () => {
    if (!archivo || subiendo || bloqueado || borrando!==null) return;
    onEvidencias?.([]);
    setSubiendo(true);
    onMutacion?.(true);
    try {
      await anulacionesBackend.subirEvidencia(idSolicitud, tipo, archivo);
      setArchivo(null);
      toast.success('Documento incorporado al expediente. Pendiente de verificación según su tipo.');
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'No se pudo registrar el documento.');
    } finally {
      setSubiendo(false);
      setRevision(r=>r+1);
      onCambio?.();
      onMutacion?.(false);
    }
  };

  const eliminar=async(item:EvidenciaLegal)=>{
    if(borrando!==null||subiendo||bloqueado||!item.puedeEliminar)return;
    onEvidencias?.([]);
    setBorrando(item.idEvidencia);
    onMutacion?.(true);
    try {
      const r=await anulacionesBackend.eliminarEvidencia(idSolicitud,item.idEvidencia);
      if(!r.success)throw new Error(r.mensaje||'No se confirmó la eliminación.');
      setPorEliminar(null);
      toast.success('Documento eliminado definitivamente.');
    }catch(err){toast.error(err instanceof Error?err.message:'No se pudo eliminar el documento.');}
    finally{setBorrando(null);setRevision(r=>r+1);onCambio?.();onMutacion?.(false);}
  };

  const abrir = async (item: EvidenciaLegal) => {
    const ventana = window.open('about:blank', '_blank');
    if (!ventana) {
      toast.error('El navegador bloqueó la pestaña del documento.');
      return;
    }
    ventana.opener = null;
    setAbriendo(item.idEvidencia);
    try {
      const enlace = await anulacionesBackend.prepararLectura(idSolicitud, item.idEvidencia);
      if (!ventana.closed) ventana.location.replace(enlace.urlLectura);
    } catch (err) {
      if (!ventana.closed) ventana.close();
      toast.error(err instanceof Error ? err.message : 'No se pudo abrir el archivo privado.');
    } finally {
      setAbriendo(null);
    }
  };

  return (
    <>
    <Card className="p-4">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-brand-900">
          <FileText className="h-4 w-4" /> {modo==='voucher'?'Voucher de devolución obligatorio':'Documentación del expediente'}
        </h3>
        <Button size="sm" icon={RefreshCw} disabled={cargando||bloqueado||subiendo||borrando!==null} onClick={() => setRevision((r) => r + 1)}>Actualizar</Button>
      </div>
      <p className="mb-4 text-xs text-brand-600">
        {modo==='voucher'?'Adjunta el comprobante de la devolución efectivamente realizada. Se conserva en el mismo expediente.':sustentoComercial?'Adjunta el sustento del desistimiento o acuerdo de cancelación de la separación. No es necesario un informe legal para una separación sin revisión jurídica.': 'Adjunta los documentos que sustentan la procedencia de la anulación y, cuando corresponda, la resolución efectiva del contrato (acuerdo, informe legal o comunicación formal).'} {modo!=='voucher'&&'El voucher de devolución se registra en la sección de devolución. Los documentos son privados.'}
      </p>
      {requisitoActual&&!cargando&&!error&&<div className={`mb-3 rounded-lg border px-3 py-2.5 text-xs leading-relaxed ${requisitoActual.idsValidos.length?'border-emerald-100 bg-emerald-50 text-emerald-800':'border-blue-100 bg-blue-50 text-brand-700'}`}><p className="font-semibold">{requisitoActual.idsValidos.length?'Documentación requerida disponible':'Documento requerido para esta etapa'}: {tituloTipo(requisitoActual.tipo)}</p><p className="mt-1">{requisitoActual.idsValidos.length?`${requisitoActual.idsValidos.length} archivo(s) válido(s). No necesitas adjuntarlos nuevamente ni seleccionarlos.`:requisitoActual.descripcion}</p></div>}
      {cargando ? <p role="status" className="text-sm text-brand-500">Cargando evidencias…</p> :
        error ? <p role="alert" className="text-sm text-rose-700">{error}</p> :
          visibles.length === 0 ? <p className="text-sm text-brand-600">{modo==='voucher'?'Todavía no se ha registrado el comprobante del egreso.':'Todavía no hay documentos de sustento registrados.'}</p> :
            <ul className="space-y-2">
              {visibles.map((item) => {
                return <li key={item.idEvidencia} className="rounded-md border border-brand-100 px-3 py-2">
                  <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="break-words text-sm font-medium text-brand-900">{item.nombreOriginal}</p>
                      <p className="mt-1 text-xs text-brand-500">
                        {tituloTipo(item.tipoDocumento)} · {(item.tamanoBytes / 1024 / 1024).toFixed(2)} MB
                        {' · '}{item.eliminacionPendiente?'Eliminación pendiente':item.archivoDisponible ? 'Archivo disponible' : 'No disponible / modificado'}
                      </p>
                      {puedeCargar&&!item.puedeEliminar&&<p className="mt-1 text-xs text-brand-500">Protegido: respalda una revisión o liquidación ya registrada.</p>}
                      {requisitoActual&&<p className={`mt-1 text-xs ${requisitoActual.idsValidos.includes(item.idEvidencia)?'text-emerald-700':'text-brand-500'}`}>{requisitoActual.idsValidos.includes(item.idEvidencia)?'Válido para la acción actual':item.tipoDocumento!==requisitoActual.tipo?'Conservado en el expediente · corresponde a otro tipo de documento':'No cumple los requisitos de esta etapa'}</p>}
                    </div>
                    <div className="flex items-center gap-2">
                      <Button size="sm" icon={ExternalLink}
                        disabled={!item.archivoDisponible || abriendo !== null}
                        onClick={() => void abrir(item)}>
                        {abriendo === item.idEvidencia ? 'Abriendo…' : 'Ver archivo'}
                      </Button>
                      {item.puedeEliminar&&<button type="button" title={item.eliminacionPendiente?'Reintentar eliminación':'Eliminar documento'} aria-label={`Eliminar ${item.nombreOriginal}`} disabled={borrando!==null||subiendo||bloqueado||cargando} onClick={()=>setPorEliminar(item)} className="inline-flex h-8 w-8 items-center justify-center rounded-md border border-rose-100 text-rose-700 hover:bg-rose-50 disabled:opacity-50"><Trash2 className="h-4 w-4"/></button>}
                    </div>
                  </div>
                </li>;
              })}
            </ul>}
      {voucherRegistrado&&!cargando&&!error&&<p className="mt-3 rounded-md bg-emerald-50 p-2 text-xs font-medium text-emerald-800">Comprobante registrado. No necesitas cargarlo nuevamente.</p>}
      {!puedeCargar&&modo!=='voucher'&&<p className="mt-3 text-xs text-brand-500">Gerencia carga los documentos desde este expediente cuando la etapa lo permite. Todos los documentos registrados forman parte del expediente. El sistema identifica automáticamente los respaldos válidos para cada etapa.</p>}
      {puedeCargar && !voucherRegistrado && <div className="mt-4 space-y-3 border-t border-brand-100 pt-4">
        <p className="text-sm font-semibold text-brand-800">{modo==='voucher'?'Adjuntar voucher de egreso':'Adjuntar documento'}</p>
        {modo!=='voucher'&&<Select aria-label="Tipo de documento legal" value={tipo}
          onChange={(e) => setTipo(e.target.value as TipoDocumentoLegal)} disabled={subiendo||bloqueado||borrando!==null}>
          {(tiposCarga??(['INFORME_LEGAL','ACUERDO_RESOLUCION','CARTA_NOTARIAL','OTRO_SUSTENTO'] as TipoDocumentoLegal[])).map(k=><option key={k} value={k}>{tituloTipo(k)}</option>)}
        </Select>}
        <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp,application/pdf,image/jpeg,image/png,image/webp" aria-label="Documento del expediente"
          disabled={subiendo||bloqueado||borrando!==null} className="block w-full text-xs" onChange={(e) => {
            setArchivo(e.target.files?.[0] ?? null);
            e.currentTarget.value = '';
          }} />
        <p className="text-xs text-brand-500">{tiposCarga?.length===1?`Adjunta un archivo de tipo ${tituloTipo(tipo)}.`:'Selecciona el tipo de documento correspondiente.'} PDF, JPG, PNG o WebP de hasta 10 MB. Al registrarlo, el sistema lo reconoce automáticamente cuando corresponde a la etapa.</p>
        {archivo && <p className="break-all text-xs text-brand-500">Seleccionado: {archivo.name}</p>}
        <Button icon={UploadCloud} variant="primary" disabled={!archivo || subiendo || bloqueado || borrando!==null}
          onClick={() => void subir()}>{subiendo ? 'Registrando…' : modo==='voucher'?'Subir voucher de egreso':'Subir y registrar evidencia'}</Button>
      </div>}
    </Card>
    <div onCancel={event=>event.stopPropagation()} onClose={event=>event.stopPropagation()}>
    <Modal open={porEliminar!==null} onClose={()=>{if(borrando===null)setPorEliminar(null)}} title="Eliminar documento" description="Esta acción no se puede deshacer." width="max-w-md" footer={<><Button disabled={borrando!==null} onClick={()=>setPorEliminar(null)}>Cancelar</Button><Button variant="danger" icon={Trash2} disabled={borrando!==null||bloqueado||!porEliminar} onClick={()=>{if(porEliminar)void eliminar(porEliminar)}}>{borrando!==null?'Eliminando…':'Eliminar definitivamente'}</Button></>}>
      <p className="text-sm leading-relaxed text-brand-700">Se eliminará el archivo del expediente y del almacenamiento privado. Se conservará el registro de auditoría de esta acción.</p>
      <p className="mt-3 break-all rounded-md border border-brand-100 bg-brand-50 p-3 text-sm font-medium text-brand-900">{porEliminar?.nombreOriginal}</p>
    </Modal>
    </div>
    </>
  );
}

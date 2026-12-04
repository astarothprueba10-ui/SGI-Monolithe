import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { FileText, RefreshCw, UploadCloud, ExternalLink, Trash2 } from 'lucide-react';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Select } from '../ui/Field';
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
  idSolicitud, puedeCargar, seleccion, onSeleccionar, tiposSeleccionables, tiposCarga
}: {
  idSolicitud: number;
  puedeCargar: boolean;
  seleccion?: number | null;
  onSeleccionar?: (id: number | null) => void;
  tiposSeleccionables?: TipoDocumentoLegal[];
  tiposCarga?:TipoDocumentoLegal[];
}) {
  const [items, setItems] = useState<EvidenciaLegal[]>([]);
  const [revision, setRevision] = useState(0);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [tipo, setTipo] = useState<TipoDocumentoLegal>(tiposCarga?.[0]??'INFORME_LEGAL');
  useEffect(()=>{if(tiposCarga?.length&&!tiposCarga.includes(tipo))setTipo(tiposCarga[0]);},[tiposCarga,tipo]);
  const [archivo, setArchivo] = useState<File | null>(null);
  const [subiendo, setSubiendo] = useState(false);
  const [borrando,setBorrando]=useState<number|null>(null);
  const [abriendo, setAbriendo] = useState<number | null>(null);

  useEffect(() => {
    let vigente = true;
    setCargando(true);
    setError(null);
    anulacionesBackend.evidencias(idSolicitud)
      .then((r) => {
        if (vigente) {
          if (r.idSolicitud !== idSolicitud || !Array.isArray(r.items)) {
            throw new Error('Respuesta de expediente inconsistente.');
          }
          setItems(r.items);
        }
      })
      .catch((err: unknown) => {
        if (vigente) setError(err instanceof Error ? err.message : 'Error consultando documentos.');
      })
      .finally(() => { if (vigente) setCargando(false); });
    return () => { vigente = false; };
  }, [idSolicitud, revision]);

  const subir = async () => {
    if (!archivo || subiendo) return;
    setSubiendo(true);
    try {
      await anulacionesBackend.subirEvidencia(idSolicitud, tipo, archivo);
      setArchivo(null);
      toast.success('Documento incorporado al expediente. Pendiente de verificación según su tipo.');
      setRevision((r) => r + 1);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'No se pudo registrar el documento.');
    } finally {
      setSubiendo(false);
    }
  };

  const eliminar=async(item:EvidenciaLegal)=>{
    if(borrando!==null||!item.puedeEliminar)return;
    if(!window.confirm('¿Eliminar definitivamente este documento del expediente y del almacenamiento privado?'))return;
    setBorrando(item.idEvidencia);
    try {
      const r=await anulacionesBackend.eliminarEvidencia(idSolicitud,item.idEvidencia);
      if(!r.success)throw new Error(r.mensaje||'No se confirmó la eliminación.');
      if(seleccion===item.idEvidencia)onSeleccionar?.(null);
      toast.success('Documento eliminado definitivamente.');
    }catch(err){toast.error(err instanceof Error?err.message:'No se pudo eliminar el documento.');}
    finally{setBorrando(null);setRevision(r=>r+1);}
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
    <Card className="p-4">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-brand-900">
          <FileText className="h-4 w-4" /> Documentación del expediente
        </h3>
        <Button size="sm" icon={RefreshCw} disabled={cargando} onClick={() => setRevision((r) => r + 1)}>Actualizar</Button>
      </div>
      <p className="mb-4 text-xs text-brand-600">
        Adjunta los documentos reales que respaldan el expediente: informe de Legal, acuerdo o comunicación de resolución, sustento de cierre y, si se autorizó un reembolso, comprobante del egreso. Los archivos son privados y subirlos no equivale a aprobarlos.
      </p>
      {cargando ? <p role="status" className="text-sm text-brand-500">Cargando evidencias…</p> :
        error ? <p role="alert" className="text-sm text-rose-700">{error}</p> :
          items.length === 0 ? <p className="text-sm text-brand-600">Todavía no hay documentos registrados.</p> :
            <ul className="space-y-2">
              {items.map((item) => {
                const sirveParaConforme = item.archivoDisponible &&
                  (tiposSeleccionables??['INFORME_LEGAL','ACUERDO_RESOLUCION']).includes(item.tipoDocumento);
                return <li key={item.idEvidencia} className="rounded-md border border-brand-100 px-3 py-2">
                  <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="break-words text-sm font-medium text-brand-900">{item.nombreOriginal}</p>
                      <p className="mt-1 text-xs text-brand-500">
                        {TITULOS[item.tipoDocumento]} · {(item.tamanoBytes / 1024 / 1024).toFixed(2)} MB
                        {' · '}{item.eliminacionPendiente?'Eliminación pendiente':item.archivoDisponible ? 'Archivo disponible' : 'No disponible / modificado'}
                      </p>
                    </div>
                    <div className="flex items-center gap-2">
                      {onSeleccionar && sirveParaConforme && <label className="flex items-center gap-1 text-xs">
                        <input type="radio" name={`dictamen-pdf-${idSolicitud}`}
                          checked={seleccion === item.idEvidencia}
                          onChange={() => onSeleccionar(item.idEvidencia)} />
                        Seleccionar evidencia
                      </label>}
                      <Button size="sm" icon={ExternalLink}
                        disabled={!item.archivoDisponible || abriendo !== null}
                        onClick={() => void abrir(item)}>
                        {abriendo === item.idEvidencia ? 'Abriendo…' : 'Ver archivo'}
                      </Button>
                      {item.puedeEliminar&&<button type="button" title={item.eliminacionPendiente?'Reintentar eliminación':'Eliminar documento'} aria-label={`Eliminar ${item.nombreOriginal}`} disabled={borrando!==null||subiendo} onClick={()=>void eliminar(item)} className="inline-flex h-8 w-8 items-center justify-center rounded-md border border-rose-100 text-rose-700 hover:bg-rose-50 disabled:opacity-50"><Trash2 className="h-4 w-4"/></button>}
                    </div>
                  </div>
                </li>;
              })}
            </ul>}
      {!puedeCargar&&<p className="mt-3 text-xs text-brand-500">Gerencia carga los documentos desde este expediente cuando la etapa lo permite. Los revisores pueden consultarlos y seleccionar la evidencia correspondiente.</p>}
      {puedeCargar && <div className="mt-4 space-y-3 border-t border-brand-100 pt-4">
        <p className="text-sm font-semibold text-brand-800">Adjuntar documento (Gerencia)</p>
        <Select aria-label="Tipo de documento legal" value={tipo}
          onChange={(e) => setTipo(e.target.value as TipoDocumentoLegal)} disabled={subiendo}>
          {(tiposCarga??(['INFORME_LEGAL','ACUERDO_RESOLUCION','CARTA_NOTARIAL','OTRO_SUSTENTO'] as TipoDocumentoLegal[])).map(k=><option key={k} value={k}>{TITULOS[k]}</option>)}
        </Select>
        <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp,application/pdf,image/jpeg,image/png,image/webp" aria-label="Documento del expediente"
          disabled={subiendo} className="block w-full text-xs" onChange={(e) => {
            setArchivo(e.target.files?.[0] ?? null);
            e.currentTarget.value = '';
          }} />
        <p className="text-xs text-brand-500">Selecciona el tipo de documento y un PDF, JPG, PNG o WebP de hasta 10 MB desde tu equipo. No se generan estos documentos automáticamente.</p>
        {archivo && <p className="break-all text-xs text-brand-500">Seleccionado: {archivo.name}</p>}
        <Button icon={UploadCloud} variant="primary" disabled={!archivo || subiendo}
          onClick={() => void subir()}>{subiendo ? 'Registrando…' : 'Subir y registrar evidencia'}</Button>
      </div>}
    </Card>
  );
}

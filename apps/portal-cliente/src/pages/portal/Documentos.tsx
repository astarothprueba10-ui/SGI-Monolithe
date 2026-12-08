import { useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { DownloadIcon, EyeIcon, FileTextIcon, FolderOpenIcon, RefreshCwIcon, LandPlotIcon, CheckCircle2Icon, FileSignatureIcon, MapIcon, ClipboardListIcon } from 'lucide-react';
import { PageHeader } from '../../components/portal/PageHeader';
import { Button } from '../../components/ui/Button';
import { Card, CardHeader } from '../../components/ui/Card';
import { ApiError } from '../../lib/apiClient';
import { portalCoreGet } from '../../lib/portalCoreApi';
import type {
  PortalDocumentoPublicado, PortalDocumentosResponse, PortalEnlaceDocumento
} from '../../types/portal-documentos-alertas';
import { formatDate } from '../../utils/format';
import type { PortalLotesContratosResponse } from '../../types/portal-lotes-contratos';
import { seleccionarOperacion } from '../../utils/seleccionLote';

type FiltroDocumento = 'TODOS' | 'CONTRATO' | 'PLANO_LOTE' | 'MEMORIA_DESCRIPTIVA';
const filtros: { valor: FiltroDocumento; texto: string }[] = [
  { valor: 'TODOS', texto: 'Todos' },
  { valor: 'CONTRATO', texto: 'Contratos' },
  { valor: 'PLANO_LOTE', texto: 'Planos publicados' },
  { valor: 'MEMORIA_DESCRIPTIVA', texto: 'Memorias descriptivas' }
];

function validarEnlace(documento: PortalEnlaceDocumento): string {
  const url = new URL(documento.urlLectura);
  if (url.protocol !== 'https:' || !url.hostname.endsWith('.supabase.co')
      || !url.pathname.startsWith('/storage/v1/object/sign/contratos-firmados-private/')
      || !url.searchParams.has('token') || documento.tipoMime !== 'application/pdf'
      || documento.expiresInSeconds > 120 || documento.expiresInSeconds <= 0) {
    throw new Error('El servidor no proporcionó un enlace de lectura válido.');
  }
  return url.href;
}

export function Documentos() {
  const navigate = useNavigate();
  const [datos, setDatos] = useState<PortalDocumentosResponse | null>(null);
  const [lotes, setLotes] = useState<PortalLotesContratosResponse | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [errorDocumento, setErrorDocumento] = useState<string | null>(null);
  const [documentoOcupado, setDocumentoOcupado] = useState<string | null>(null);
  const [filtro, setFiltro] = useState<FiltroDocumento>('TODOS');
  const [venta, setVenta] = useState<string|null>(null);
  const [version, setVersion] = useState(0);

  useEffect(() => {
    const abort = new AbortController();
    setCargando(true);
    setError(null);
    void Promise.all([
      portalCoreGet<PortalDocumentosResponse>('/portal-cliente/documentos', abort.signal),
      portalCoreGet<PortalLotesContratosResponse>('/portal-cliente/lotes-contratos', abort.signal)
    ]).then(([r,l]) => { if (!abort.signal.aborted) {setDatos(r);setLotes(l);} })
      .catch((err: unknown) => {
        if (abort.signal.aborted) return;
        setDatos(null);setLotes(null);
        if (err instanceof ApiError && err.status === 401) {
          navigate('/login', { replace: true });
          return;
        }
        setError(err instanceof Error ? err.message : 'No se pudo consultar el expediente.');
      })
      .finally(() => { if (!abort.signal.aborted) setCargando(false); });
    return () => abort.abort();
  }, [navigate,version]);

  const items = datos?.items ?? [];
  const operaciones=lotes?.items??[];
  const actual=seleccionarOperacion(operaciones,venta)??operaciones[0]??null;
  const documentosLote=useMemo(()=>items.filter(d=>actual!==null&&d.idVenta===actual.idVenta),[items,actual]);
  const corresponde=(d:PortalDocumentoPublicado,t:FiltroDocumento)=>t==='TODOS'||(t==='CONTRATO'?d.tipo==='CONTRATO':d.categoria===t);
  const visibles=useMemo(()=>documentosLote.filter(d=>corresponde(d,filtro)),[documentosLote,filtro]);

  async function abrirDocumento(d: PortalDocumentoPublicado, descargar: boolean) {
    if (documentoOcupado !== null) return;
    const llave = d.tipo + '-' + d.idDocumento;
    setDocumentoOcupado(llave);
    setErrorDocumento(null);
    try {
      const enlace = await portalCoreGet<PortalEnlaceDocumento>(
        `/portal-cliente/documentos/${d.tipo}/${d.idDocumento}/url-firmada`);
      const url = validarEnlace(enlace);
      if (!descargar) {
        const pestaña = window.open(url, '_blank', 'noopener,noreferrer');
        if (!pestaña) window.location.assign(url);
      } else {
        const respuesta = await fetch(url, { cache: 'no-store', credentials: 'omit' });
        if (!respuesta.ok) throw new Error('El archivo ya no está disponible para descarga.');
        const blob = await respuesta.blob();
        if (blob.size < 1 || blob.size > 10485760) {
          throw new Error('El PDF no superó la verificación de tamaño.');
        }
        const temporal = URL.createObjectURL(blob);
        try {
          const enlaceDescarga = document.createElement('a');
          enlaceDescarga.href = temporal;
          enlaceDescarga.download = d.nombreArchivo.replace(/[^a-zA-Z0-9._ -]/g, '_');
          document.body.appendChild(enlaceDescarga);
          enlaceDescarga.click();
          enlaceDescarga.remove();
        } finally {
          window.setTimeout(() => URL.revokeObjectURL(temporal), 1500);
        }
      }
    } catch (err: unknown) {
      if (err instanceof ApiError && err.status === 401) {
        navigate('/login', { replace: true });
      } else {
        setErrorDocumento(err instanceof Error ? err.message : 'No fue posible abrir el documento.');
      }
    } finally {
      setDocumentoOcupado(null);
    }
  }

  return <div className="space-y-6">
    <PageHeader eyebrow="Documentos" title="Documentación de mis compras"
      description="Consulta y descarga los documentos publicados de cada uno de tus lotes." />
    {cargando && <Card as="section" className="p-7">
      <p role="status" className="text-sm text-slateux-600">Consultando los documentos de tus compras…</p>
    </Card>}
    {error && <Card as="section" className="border-danger-200 p-6">
      <p role="alert" className="text-sm text-danger-700">{error}</p>
      <Button variant="secondary" size="sm" className="mt-3" onClick={()=>setVersion(v=>v+1)} icon={<RefreshCwIcon className="h-4 w-4"/>}>Reintentar</Button>
    </Card>}
    {!cargando&&!error&&datos&&lotes&&<>
      {operaciones.length>0?<div className="space-y-2">
        <p className="text-xs font-semibold text-ink-700">Selecciona tu lote</p>
        <div role="group" aria-label="Mis operaciones inmobiliarias" className="grid grid-cols-1 gap-2 sm:flex sm:flex-wrap">
          {operaciones.map(x=>{const seleccionada=x.idVenta===actual?.idVenta;return <button type="button" key={x.idVenta}
            aria-pressed={seleccionada} onClick={()=>{setVenta(String(x.idVenta));setFiltro('TODOS');setErrorDocumento(null);}}
            className={'group inline-flex min-h-14 min-w-0 items-center gap-3 rounded-xl border px-4 py-2.5 text-left text-sm font-semibold transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink-700 sm:min-w-[180px] '+(seleccionada?'border-ink-800 bg-ink-800 text-white shadow-sm':'border-slateux-200 bg-white text-ink-700 hover:border-brass-400 hover:bg-brass-50')}>
            <span className={'flex h-9 w-9 shrink-0 items-center justify-center rounded-lg '+(seleccionada?'bg-white/10 text-brass-400':'bg-brass-50 text-brass-600')}><LandPlotIcon className="h-5 w-5"/></span>
            <span className="min-w-0 flex-1 break-words">{x.lote.manzana??x.lote.codigoManzana??'Manzana'} · Lote {x.lote.numero}</span>
            {seleccionada&&<CheckCircle2Icon className="h-4 w-4 shrink-0 text-brass-400"/>}
          </button>})}
        </div>
      </div>:<Card as="section" className="p-7"><h2 className="font-semibold text-ink-800">Sin lotes vinculados</h2><p className="mt-2 text-sm text-slateux-600">No hay compras asociadas a tu cuenta.</p></Card>}
      {actual&&<Card as="section" className="overflow-hidden">
        <CardHeader title="Mis documentos" description={actual.proyecto.nombre+' · '+actual.codigoVenta}
          icon={<FolderOpenIcon className="h-5 w-5"/>}
          action={<span className="rounded-full bg-brass-50 px-3 py-1 text-xs font-semibold text-brass-600">{documentosLote.length} {documentosLote.length===1?'documento':'documentos'}</span>}/>
        <div role="group" aria-label="Filtrar por tipo de documento" className="flex flex-wrap gap-2 border-b border-slateux-200 bg-slateux-50/60 px-4 py-4 sm:px-5">
          {filtros.map(o=><button key={o.valor} type="button" aria-pressed={filtro===o.valor} onClick={()=>setFiltro(o.valor)}
            className={'inline-flex items-center gap-2 rounded-lg border px-3 py-2 text-xs font-semibold transition-colors focus-visible:ring-2 focus-visible:ring-brass-400 '+(filtro===o.valor?'border-ink-800 bg-ink-800 text-white':'border-slateux-200 bg-white text-slateux-600 hover:border-brass-400')}>
            {o.texto}<span className={'rounded-full px-1.5 py-0.5 text-[10px] '+(filtro===o.valor?'bg-white/15 text-white':'bg-slateux-100 text-slateux-600')}>{documentosLote.filter(d=>corresponde(d,o.valor)).length}</span>
          </button>)}
        </div>
        {errorDocumento&&<p role="alert" className="m-4 rounded-field bg-danger-50 p-3 text-sm text-danger-700">{errorDocumento}</p>}
        {visibles.length===0?<div className="flex min-h-52 flex-col items-center justify-center gap-3 p-8 text-center">
          <span className="rounded-2xl bg-slateux-100 p-4 text-slateux-500"><FolderOpenIcon className="h-7 w-7"/></span>
          <p className="font-semibold text-ink-800">{documentosLote.length===0?'Este lote aún no tiene documentos publicados':'No hay documentos de esta categoría'}</p>
          <p className="max-w-sm text-xs leading-relaxed text-slateux-600">{documentosLote.length===0?'Aquí encontrarás los archivos cuando el área responsable los publique.':'Selecciona otro tipo de documento para consultar los archivos disponibles.'}</p>
        </div>:<div className="p-3 sm:p-5">
          <div className="hidden grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)_minmax(0,.65fr)_auto] gap-4 px-4 pb-3 text-[11px] font-semibold uppercase tracking-wide text-slateux-500 lg:grid"><span>Documento</span><span>Contrato</span><span>Publicación</span><span>Acciones</span></div>
          <ul className="space-y-3">
            {visibles.map(d=>{
              const ocupado=documentoOcupado===d.tipo+'-'+d.idDocumento;
              const Icon=d.tipo==='CONTRATO'?FileSignatureIcon:d.categoria==='PLANO_LOTE'?MapIcon:d.categoria==='MEMORIA_DESCRIPTIVA'?ClipboardListIcon:FileTextIcon;
              const categoria=d.tipo==='CONTRATO'?'Contrato':d.categoria==='PLANO_LOTE'?'Plano del lote':d.categoria==='MEMORIA_DESCRIPTIVA'?'Memoria descriptiva':'Anexo';
              return <li key={d.tipo+'-'+d.idDocumento} className="grid min-w-0 gap-4 rounded-xl border border-slateux-200 bg-white p-4 transition-colors hover:border-brass-400 lg:grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)_minmax(0,.65fr)_auto] lg:items-center">
                <div className="flex min-w-0 items-start gap-3">
                  <span className={'flex h-11 w-11 shrink-0 items-center justify-center rounded-xl '+(d.tipo==='CONTRATO'?'bg-brass-50 text-brass-600':d.categoria==='PLANO_LOTE'?'bg-sky-50 text-sky-700':'bg-slateux-100 text-ink-700')}><Icon className="h-5 w-5"/></span>
                  <div className="min-w-0"><p className="break-words text-sm font-semibold text-ink-800">{d.nombre}</p>
                    <p className="mt-1 text-xs text-slateux-600">{categoria} · PDF · {(d.tamanioBytes/1024).toFixed(0)} KiB</p>
                  </div>
                </div>
                <div className="min-w-0"><p className="break-all text-xs font-medium text-ink-700">{d.codigoContrato}</p><p className="mt-1 text-xs text-slateux-500">Versión {d.numeroVersion}</p></div>
                <p className="text-xs text-slateux-600">{formatDate(d.fechaPublicacion)}</p>
                <div className="flex flex-wrap gap-2 border-t border-slateux-100 pt-3 lg:justify-end lg:border-0 lg:pt-0">
                  <Button variant="ghost" size="sm" disabled={documentoOcupado!==null} loading={ocupado} icon={<EyeIcon className="h-4 w-4"/>} onClick={()=>void abrirDocumento(d,false)}>Ver</Button>
                  <Button variant="secondary" size="sm" disabled={documentoOcupado!==null} icon={<DownloadIcon className="h-4 w-4"/>} onClick={()=>void abrirDocumento(d,true)}>Descargar</Button>
                </div>
              </li>
            })}
          </ul>
        </div>}
      </Card>}
    </>}
  </div>;
}

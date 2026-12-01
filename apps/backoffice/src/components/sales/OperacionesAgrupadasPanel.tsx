import { useEffect, useState } from 'react';
import { LayersIcon, RefreshCwIcon, FolderOpenIcon } from 'lucide-react';
import { Card, CardHeader } from '../ui/Card';
import { Button } from '../ui/Button';
import { EmptyState } from '../ui/Feedback';
import { Table, TD, TH, TR } from '../ui/Table';
import { crmBackend, type CrmOperacionesAgrupadasPage } from '../../services/crmBackend';
import { currency } from '../../utils/format';

const fecha=(v:string)=>new Date(v).toLocaleDateString('es-PE',{timeZone:'America/Lima'});
const msg=(e:unknown)=>e instanceof Error?e.message:'No se pudo completar la consulta.';

/** Bandeja de consulta; la formalización se realiza únicamente desde Ventas. */
export function OperacionesAgrupadasPanel(){
  const [cargando,setCargando]=useState(true);
  const [listado,setListado]=useState<CrmOperacionesAgrupadasPage|null>(null);
  const [pagina,setPagina]=useState(1);
  const [revision,setRevision]=useState(0);
  const [error,setError]=useState('');
  const [expandido,setExpandido]=useState<number|null>(null);
  useEffect(()=>{
    let live=true;
    setCargando(true);setError('');
    void crmBackend.listarOperacionesAgrupadas(pagina,20)
      .then(data=>{if(live)setListado(data);})
      .catch(e=>{if(live){setListado(null);setError(msg(e));}})
      .finally(()=>{if(live)setCargando(false);});
    return ()=>{live=false;};
  },[pagina,revision]);
  return <section className="space-y-5">
    <Card>
      <CardHeader title="Expedientes de negociaciones agrupadas"
        description="Una persona por expediente, varios lotes con ventas y contratos separados."
        actions={<Button size="sm" variant="secondary" icon={RefreshCwIcon}
          disabled={cargando} onClick={()=>setRevision(n=>n+1)}>Actualizar</Button>}/>
      {cargando&&<p className="p-5 text-sm text-brand-500">Consultando negociaciones…</p>}
      {error&&<p role="alert" className="p-5 text-sm text-red-700">{error}</p>}
      {!cargando&&!error&&!listado?.items.length&&
        <EmptyState title="Todavía no hay negociaciones agrupadas"
          description="Las compras múltiples registradas desde Ventas aparecerán aquí cuando exista un expediente agrupado."/>}
      {!cargando&&!error&&Boolean(listado?.items.length)&&<div className="space-y-3 p-4">
        {listado?.items.map(operacion=>{
          const abierto=expandido===operacion.idOperacion;
          const incidencias=operacion.lotes.some(x=>x.estadoVenta==='ANULADA');
          return <article className="overflow-hidden rounded-xl border border-brand-200" key={operacion.idOperacion}>
            <div className="flex flex-wrap items-center justify-between gap-3 bg-brand-50/60 px-4 py-3">
              <div className="min-w-0">
                <div className="flex items-center gap-2">
                  <LayersIcon className="h-4 w-4 text-brand-700"/>
                  <h3 className="font-mono text-sm font-bold text-brand-900">{operacion.codigo}</h3>
                  <span className="rounded-md border border-brand-200 bg-white px-2 py-0.5 text-[11px] text-brand-700">
                    {operacion.cantidadVentas}/{operacion.cantidadLotes} ventas
                  </span>
                </div>
                <p className="mt-1 font-semibold text-brand-900">{operacion.comprador}</p>
                <p className="text-xs text-brand-500">
                  {operacion.codigoCliente||'Prospecto aún no convertido'} · {fecha(operacion.fechaCreacion)}
                  {incidencias?' · Tiene ventas anuladas':''}
                </p>
              </div>
              <Button variant="secondary" size="sm" icon={FolderOpenIcon}
                onClick={()=>setExpandido(abierto?null:operacion.idOperacion)}>
                {abierto?'Cerrar detalle':'Abrir expediente'}
              </Button>
            </div>
            {abierto&&<div className="space-y-3 p-4">
              {operacion.observaciones&&<p className="text-xs text-brand-600">
                <strong>Notas:</strong> {operacion.observaciones}
              </p>}
              <div className="overflow-x-auto">
                <Table head={<>
                  <TH>Proyecto y lote</TH><TH>Modalidad</TH>
                  <TH>Venta / contrato</TH><TH align="right">Importe venta</TH><TH align="right">Estado de vinculación</TH>
                </>}>
                  {operacion.lotes.map(lote=><TR key={lote.idItem}>
                    <TD className="min-w-[200px]">
                      <span className="block">{lote.proyecto}</span>
                      <strong className="font-mono text-brand-900">{lote.codigoLote}</strong>
                    </TD>
                    <TD>{lote.modalidad==='CONTADO'?'Contado':'Financiado'}</TD>
                    <TD className="min-w-[205px]">
                      <span className="block font-mono">{lote.codigoVenta||'Pendiente de formalización'}</span>
                      <span className="block font-mono text-xs text-brand-500">
                        {lote.codigoContrato||'Contrato por lote pendiente'}
                      </span>
                      {lote.codigoPlan&&<span className="block text-xs text-brand-500">
                        Plan: {lote.codigoPlan}
                      </span>}
                      {lote.estadoVenta&&<span className="block text-xs text-brand-500">
                        {lote.estadoVenta} · {lote.estadoContrato??'Sin firma'}
                      </span>}
                    </TD>
                    <TD align="right" className="whitespace-nowrap">
                      {lote.precioVenta!==null?currency(lote.precioVenta):'Por validar'}
                    </TD>
                    <TD align="right">
                      <span className={'text-xs font-semibold '+(lote.idVenta?'text-emerald-700':'text-amber-800')}>{lote.idVenta?'Venta vinculada':'Pendiente de formalización'}</span>
                    </TD>
                  </TR>)}
                </Table>
              </div>
              <p className="text-xs text-brand-500">
                Una negociación puede estar parcialmente formalizada; cada contrato y obligación
                financiera se conserva íntegra en su venta por lote.
              </p>
            </div>}
          </article>;
        })}
        {(listado?.paginas??1)>1&&<div className="flex items-center justify-between px-2 py-2 text-xs text-brand-600">
          <span>Página {pagina} de {listado?.paginas}</span>
          <div className="flex gap-2">
            <Button size="sm" variant="secondary" disabled={pagina<=1}
              onClick={()=>setPagina(p=>Math.max(1,p-1))}>Anterior</Button>
            <Button size="sm" variant="secondary" disabled={pagina>=(listado?.paginas??1)}
              onClick={()=>setPagina(p=>p+1)}>Siguiente</Button>
          </div>
        </div>}
      </div>}
    </Card>

  </section>;
}

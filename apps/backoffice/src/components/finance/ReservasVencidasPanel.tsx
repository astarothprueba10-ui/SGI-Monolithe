import { useEffect, useState } from 'react';
import { RefreshCwIcon } from 'lucide-react';
import { Card, CardHeader } from '../ui/Card';
import { Alert, EmptyState } from '../ui/Feedback';
import { Button } from '../ui/Button';
import { Table,TD,TH,TR } from '../ui/Table';
import { crmBackend,type CrmReservasVencidasRevision } from '../../services/crmBackend';
import { Pagination } from '../ui/Pagination';
import { FiltrosSeparacion,useFiltrosSeparacion } from './FiltrosSeparacion';
import { Select,SearchInput } from '../ui/Field';
import { moneySeparacion } from './separacionesFinanceFormat';
const PAGE_SIZE = 15;

const fecha=(v:string)=>new Date(v).toLocaleDateString('es-PE',{timeZone:'America/Lima'});
export function ReservasVencidasPanel(){
  const filtros=useFiltrosSeparacion();
  const [estado,setEstado]=useState('TODOS');
  const [buscar,setBuscar]=useState('');
  const [consulta,setConsulta]=useState('');
  const [datos,setDatos]=useState<CrmReservasVencidasRevision|null>(null);
  const [error,setError]=useState('');
  const [loading,setLoading]=useState(true);
  const [revision,setRevision]=useState(0);
  const [page,setPage]=useState(1);
  useEffect(()=>{const timer=window.setTimeout(()=>{setPage(1);setConsulta(buscar.trim().slice(0,120));},350);return()=>window.clearTimeout(timer);},[buscar]);
  useEffect(()=>{
    if(filtros.invalido){setDatos(null);setLoading(false);setError('');return;}
    let active=true;setLoading(true);setError('');
    void crmBackend.reservasVencidasRevision({estado,busqueda:consulta,pagina:page,tamano:PAGE_SIZE,metodo:filtros.metodo,desde:filtros.desde,hasta:filtros.hasta})
      .then(x=>{if(active){setDatos(x);setPage(p=>Math.min(p,Math.max(1,x.paginas??1)));}})
      .catch(e=>{if(active){setDatos(null);setError(e instanceof Error?e.message:'No fue posible consultar separaciones vencidas.');}})
      .finally(()=>{if(active)setLoading(false);});
    return ()=>{active=false;};
  },[revision,page,estado,consulta,filtros.metodo,filtros.desde,filtros.hasta,filtros.invalido]);
  return <div className="space-y-4">
    <Alert tone="warning" title="Protección de dinero y disponibilidad de lotes">
      El vencimiento comercial no devuelve dinero ni reactiva la reserva. Los pagos y comprobantes se conservan para revisión financiera.
    </Alert>
    <Card>
      <CardHeader title="Separaciones con plazo vencido"
        description="Separaciones fuera de plazo y sus pagos registrados; la anulación comercial no revierte dinero."
        actions={<Button variant="secondary" icon={RefreshCwIcon}
          disabled={loading} onClick={()=>setRevision(n=>n+1)}>Actualizar</Button>}/>
      <div className="space-y-3 p-4">
        <div className="flex flex-wrap items-end gap-3">
          <SearchInput className="w-full sm:max-w-md" label="Buscar reservas vencidas" placeholder="Buscar reserva, proyecto o lote" value={buscar} onValueChange={setBuscar}/>
          <label className="text-xs text-brand-600">Estado<Select value={estado} onChange={ev=>{setEstado(ev.target.value);setPage(1);}}>
            <option value="TODOS">Todos los estados</option><option value="VENCIDA">Anulada · Plazo vencido</option><option value="PENDIENTE">Pendiente</option><option value="VIGENTE">Vigente</option>
          </Select></label>
        </div>
        <FiltrosSeparacion f={filtros} onChange={()=>setPage(1)} fechaLabel="Vencimiento"/>
      </div>
      {error&&<div className="p-4"><Alert tone="danger" title="Error al consultar separaciones">{error}</Alert></div>}
      {loading&&<p className="p-5 text-sm text-brand-500">Consultando separaciones vencidas…</p>}
      {!loading&&!error&&datos?.items.length===0&&
        <EmptyState title="Sin reservas vencidas" description="No existen separaciones fuera de plazo."/>}
      {!loading&&!error&&Boolean(datos?.items.length)&&<>
        <Table columnWidths={[145,300,125,200,180,145,145]} head={<>
          <TH>Reserva</TH><TH>Proyecto / lote</TH><TH>Venció</TH>
          <TH>Estado registrado</TH><TH>Método de pago</TH><TH align="right">Monto separación</TH>
          <TH align="right">Pago confirmado</TH>
        </>}>
          {datos?.items.map(item=><TR key={item.idReserva}>
            <TD className="whitespace-nowrap font-semibold text-brand-900">{item.codigo}</TD>
            <TD className="min-w-[200px]">{item.proyecto}
              <span className="block font-mono text-xs font-semibold text-brand-700">{item.codigoLote}</span>
              <span className="block text-xs text-brand-500">Lote: {item.estadoLote}</span>
            </TD>
            <TD className="whitespace-nowrap text-red-700">{fecha(item.fechaVencimiento)}</TD>
            <TD>{item.estadoReserva === 'VENCIDA' ? 'Anulada · Plazo vencido' : item.estadoReserva}</TD>
            <TD>{item.metodosPago??'—'}</TD>
            <TD align="right" className="whitespace-nowrap">{moneySeparacion(item.montoReserva)}</TD>
            <TD align="right" className="whitespace-nowrap">{moneySeparacion(item.montoConfirmado)}</TD>
          </TR>)}
        </Table>
        <Pagination page={page} pageSize={PAGE_SIZE} total={datos?.total??0} onPageChange={setPage}/>
      </>}
    </Card>
  </div>;
}

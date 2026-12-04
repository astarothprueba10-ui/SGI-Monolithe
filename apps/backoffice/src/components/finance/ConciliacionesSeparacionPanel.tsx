
import { useEffect, useState } from 'react';
import {
    crmBackend,
    type CrmConciliacionSeparacion,
    type CrmConciliacionesResponse
} from '../../services/crmBackend';
import { ConciliarPagoSeparacionModal } from './ConciliarPagoSeparacionModal';
import { Gate } from '../auth/PermissionRoute';
import { Card } from '../ui/Card';
import { Button } from '../ui/Button';
import { Table, TD, TH, TR } from '../ui/Table';
import { Pagination } from '../ui/Pagination';
import { StatusBadge } from '../ui/Badge';
import { FiltrosSeparacion,useFiltrosSeparacion } from './FiltrosSeparacion';
import { moneySeparacion, fechaSeparacion } from './separacionesFinanceFormat';

type Estado = 'TODOS' | 'PENDIENTE' | 'CONCILIADO' | 'REQUIERE_REVISION';

const PAGE_SIZE = 15;
export function ConciliacionesSeparacionPanel({ estadoInicial = 'TODOS', fijarEstado = false,onCambio }: { estadoInicial?: Estado; fijarEstado?: boolean;onCambio?:()=>void } = {}) {
    const filtros=useFiltrosSeparacion();
    const mostrarAccion=!(fijarEstado&&estadoInicial==='CONCILIADO');
    const [items, setItems] = useState<CrmConciliacionSeparacion[]>([]);
    const [cuentas, setCuentas] =
        useState<CrmConciliacionesResponse['cuentas']>([]);

    const [categorias, setCategorias] =
        useState<CrmConciliacionesResponse['categorias']>([]);

    const [pagoSeleccionado, setPagoSeleccionado] =
        useState<CrmConciliacionSeparacion | null>(null);
    const estado=estadoInicial;
    const [busqueda, setBusqueda] = useState('');
    const [busquedaAplicada, setBusquedaAplicada] = useState('');
    const [pagina, setPagina] = useState(1);
    const [total, setTotal] = useState(0);
    const [revision, setRevision] = useState(0);
    const [cargando, setCargando] = useState(true);
    const [error, setError] = useState<string | null>(null);

    useEffect(() => {
        if(filtros.invalido){setItems([]);setTotal(0);setCargando(false);setError(null);return;}
        let vigente = true;

        const cargar = async () => {
            setCargando(true);
            setError(null);

            try {
                const resultado = await crmBackend.listarConciliacionesSeparacion({
                    estado,
                    busqueda: busquedaAplicada,
                    pagina,
                    tamano: PAGE_SIZE,metodo:filtros.metodo,desde:filtros.desde,hasta:filtros.hasta,idProyecto:filtros.proyecto||undefined,idCuenta:filtros.cuenta||undefined
                });

                if (!vigente) return;

                filtros.setProyectos(resultado.proyectos??[]);filtros.setCuentas(resultado.cuentasFiltro??[]);
                setItems(resultado.items ?? []);
                setCuentas(resultado.cuentas ?? []);
                setCategorias(resultado.categorias ?? []);
                setTotal(resultado.total ?? 0);
                const ultima = Math.max(1, Math.ceil((resultado.total ?? 0) / PAGE_SIZE));
                if (pagina > ultima) setPagina(ultima);
            } catch (err) {
                if (!vigente) return;

                setItems([]);
                setCuentas([]);
                setCategorias([]);
                setTotal(0);
                setError(
                    err instanceof Error
                        ? err.message
                        : 'No se pudieron cargar las conciliaciones.'
                );
            } finally {
                if (vigente) setCargando(false);
            }
        };

        void cargar();

        return () => {
            vigente = false;
        };
    }, [estado, busquedaAplicada, pagina, revision,filtros.metodo,filtros.desde,filtros.hasta,filtros.proyecto,filtros.cuenta,filtros.invalido]);

    useEffect(() => {
        const timer = window.setTimeout(() => {
            setPagina(1);
            setBusquedaAplicada(busqueda.trim().slice(0,120));
        }, 350);
        return () => window.clearTimeout(timer);
    }, [busqueda]);

    return (
        <div className="space-y-4">
            <Card className="p-4">
                <FiltrosSeparacion f={filtros} mostrarCuenta fechaLabel="Operación"
                    search={busqueda} onSearchChange={setBusqueda}
                    searchLabel="Buscar conciliaciones de separación" placeholder="Buscar pago, comprador, lote o venta"
                    onChange={()=>setPagina(1)}
                    onReset={()=>{setBusqueda('');setBusquedaAplicada('');setPagina(1);setRevision(n=>n+1);}}/>
            </Card>

            <Card>
                {cargando ? (
                    <p className="p-6 text-sm text-brand-500">
                        Consultando conciliaciones en Finanzas...
                    </p>
                ) : error ? (
                    <div className="space-y-2 p-6">
                        <p className="text-sm font-medium text-red-700">
                            No se pudieron consultar las conciliaciones.
                        </p>
                        <p className="text-xs text-brand-500">{error}</p>
                    </div>
                ) : items.length === 0 ? (
                    <p className="p-6 text-sm text-brand-500">
                        No existen conciliaciones para los filtros seleccionados.
                    </p>
                ) : (
                    <Table columnWidths={[125,290,200,310,170,200,140,150,...(mostrarAccion?[125]:[])]}
                        head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Separación / venta</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Estado</TH>{mostrarAccion&&<TH>Acción</TH>}</>}>
                        {items.map(item => <TR key={item.id_pago}>
                          <TD className="whitespace-nowrap">{fechaSeparacion(item.fecha_operacion)}</TD>
                          <TD><p className="break-all font-semibold text-brand-900">{item.codigo_pago}</p><p className="text-xs text-brand-500">{item.comprador}</p></TD>
                          <TD><p>{item.codigo_reserva}</p>{item.codigo_venta&&<p className="text-xs text-brand-500">{item.codigo_venta}</p>}</TD>
                          <TD><p>{item.proyecto??'—'}</p><p className="text-xs text-brand-500">{item.lotes_grupo || item.codigo_lote}</p></TD>
                          <TD>{item.nombre_metodo_pago??item.metodo_pago}</TD>
                          <TD><p>{item.cuenta_receptora || item.codigo_cuenta || 'Sin cuenta asignada'}</p>{item.cuenta_demo&&<p className="text-xs font-semibold text-amber-700">CUENTA DEMO</p>}{item.codigo_movimiento&&<p className="text-xs text-brand-500">{item.codigo_movimiento}</p>}</TD>
                          <TD align="right" className="font-semibold whitespace-nowrap">{moneySeparacion(item.monto,item.moneda)}</TD>
                          <TD><StatusBadge status={item.estado_conciliacion==='CONCILIADO'?'Conciliado':item.estado_conciliacion==='PENDIENTE'?'Por conciliar':'Requiere revisión'} className={item.estado_conciliacion==='CONCILIADO'&&!item.cuenta_demo?'bg-emerald-50 text-emerald-700 border-emerald-200':'bg-amber-50 text-amber-800 border-amber-200'}/></TD>
                          {mostrarAccion&&<TD>{item.estado_conciliacion==='PENDIENTE'&&<Gate permission="finance.edit"><Button type="button" size="sm" variant="primary" onClick={()=>setPagoSeleccionado(item)}>Conciliar</Button></Gate>}</TD>}
                        </TR>)}
                    </Table>
                )}

                {!cargando&&!error&&<Pagination page={pagina} pageSize={PAGE_SIZE} total={total} onPageChange={setPagina}/>}

            </Card>

            {pagoSeleccionado && (
                <ConciliarPagoSeparacionModal
                    item={pagoSeleccionado}
                    cuentas={cuentas}
                    categorias={categorias}
                    onClose={() => setPagoSeleccionado(null)}
                    onConciliado={() => {
                        setRevision((valor) => valor + 1);onCambio?.();
                    }}
                />
            )}

        </div>
    );
}

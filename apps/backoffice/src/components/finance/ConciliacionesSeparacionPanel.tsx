
import { useEffect, useState, type FormEvent } from 'react';
import {
    crmBackend,
    type CrmConciliacionSeparacion,
    type CrmConciliacionesResponse
} from '../../services/crmBackend';
import { ConciliarPagoSeparacionModal } from './ConciliarPagoSeparacionModal';
import { Gate } from '../auth/PermissionRoute';
import { Card } from '../ui/Card';
import { Button } from '../ui/Button';
import { Input, Select } from '../ui/Field';
import { Table, TD, TH, TR } from '../ui/Table';
import { Pagination } from '../ui/Pagination';
import { StatusBadge } from '../ui/Badge';
import { moneySeparacion, fechaSeparacion } from './separacionesFinanceFormat';

type Estado = 'TODOS' | 'PENDIENTE' | 'CONCILIADO' | 'REQUIERE_REVISION';

const PAGE_SIZE = 15;
export function ConciliacionesSeparacionPanel({ estadoInicial = 'TODOS', fijarEstado = false }: { estadoInicial?: Estado; fijarEstado?: boolean } = {}) {
    const [items, setItems] = useState<CrmConciliacionSeparacion[]>([]);
    const [cuentas, setCuentas] =
        useState<CrmConciliacionesResponse['cuentas']>([]);

    const [categorias, setCategorias] =
        useState<CrmConciliacionesResponse['categorias']>([]);

    const [pagoSeleccionado, setPagoSeleccionado] =
        useState<CrmConciliacionSeparacion | null>(null);
    const [estado, setEstado] = useState<Estado>(estadoInicial);
    const [busqueda, setBusqueda] = useState('');
    const [busquedaAplicada, setBusquedaAplicada] = useState('');
    const [pagina, setPagina] = useState(1);
    const [total, setTotal] = useState(0);
    const [revision, setRevision] = useState(0);
    const [cargando, setCargando] = useState(true);
    const [error, setError] = useState<string | null>(null);

    useEffect(() => {
        let vigente = true;

        const cargar = async () => {
            setCargando(true);
            setError(null);

            try {
                const resultado = await crmBackend.listarConciliacionesSeparacion({
                    estado,
                    busqueda: busquedaAplicada,
                    pagina,
                    tamano: PAGE_SIZE
                });

                if (!vigente) return;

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
    }, [estado, busquedaAplicada, pagina, revision]);

    const buscar = (e: FormEvent) => {
        e.preventDefault();
        setPagina(1);
        setBusquedaAplicada(busqueda.trim());
        setRevision((valor) => valor + 1);
    };

    return (
        <div className="space-y-4">
            <div className="rounded-lg border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900">
                Los movimientos vinculados a cuentas DEMO son simulaciones
                académicas y no representan ingresos bancarios reales.
            </div>

            <Card className="p-4">
                <form
                    onSubmit={buscar}
                    className="flex flex-wrap items-end justify-between gap-3"
                >
                    <div className="flex min-w-0 flex-1 gap-2">
                        <Input
                            value={busqueda}
                            onChange={(e) => setBusqueda(e.target.value)}
                            placeholder="Buscar pago, comprador, lote o venta"
                            className="w-full"
                        />
                        <Button type="submit" variant="secondary">
                            Buscar
                        </Button>
                    </div>

                    {!fijarEstado && <Select
                        value={estado}
                        onChange={(e) => {
                            setEstado(e.target.value as Estado);
                            setPagina(1);
                        }}
                    >
                        <option value="TODOS">Todos los estados</option>
                        <option value="PENDIENTE">Pendientes</option>
                        <option value="CONCILIADO">Conciliados</option>
                        <option value="REQUIERE_REVISION">Requieren revisión</option>
                    </Select>}

                    <Button
                        type="button"
                        variant="secondary"
                        onClick={() => setRevision((valor) => valor + 1)}
                    >
                        Actualizar
                    </Button>
                </form>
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
                    <Table columnWidths={[125,290,200,180,170,200,140,170,125]}
                        head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Reserva / venta</TH><TH>Lote</TH><TH>Método</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Estado</TH><TH>Acción</TH></>}>
                        {items.map(item => <TR key={item.id_pago}>
                          <TD className="whitespace-nowrap">{fechaSeparacion(item.fecha_operacion)}</TD>
                          <TD><p className="break-all font-semibold text-brand-900">{item.codigo_pago}</p><p className="text-xs text-brand-500">{item.comprador}</p></TD>
                          <TD><p>{item.codigo_reserva}</p>{item.codigo_venta&&<p className="text-xs text-brand-500">{item.codigo_venta}</p>}</TD>
                          <TD>{item.lotes_grupo || item.codigo_lote}</TD>
                          <TD>{item.metodo_pago==='YAPE_PLIN'?'Yape / Plin':item.metodo_pago}</TD>
                          <TD><p>{item.codigo_cuenta || 'Sin cuenta asignada'}</p>{item.cuenta_demo&&<p className="text-xs font-semibold text-amber-700">CUENTA DEMO</p>}{item.codigo_movimiento&&<p className="text-xs text-brand-500">{item.codigo_movimiento}</p>}</TD>
                          <TD align="right" className="font-semibold whitespace-nowrap">{moneySeparacion(item.monto,item.moneda)}</TD>
                          <TD><StatusBadge status={item.estado_conciliacion==='CONCILIADO'?(item.cuenta_demo?'Conciliado (demo)':'Conciliado'):item.estado_conciliacion==='PENDIENTE'?'Por conciliar':'Requiere revisión'} className={item.estado_conciliacion==='CONCILIADO'&&!item.cuenta_demo?'bg-emerald-50 text-emerald-700 border-emerald-200':'bg-amber-50 text-amber-800 border-amber-200'}/></TD>
                          <TD>{item.estado_conciliacion==='PENDIENTE'&&<Gate permission="finance.edit"><Button type="button" size="sm" variant="primary" onClick={()=>setPagoSeleccionado(item)}>Conciliar</Button></Gate>}</TD>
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
                        setRevision((valor) => valor + 1);
                    }}
                />
            )}

        </div>
    );
}

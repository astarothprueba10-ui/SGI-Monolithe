import { useState } from 'react';
import { Card, CardHeader } from '../ui/Card';
import { SeparacionVouchersPanel } from './SeparacionVouchersPanel';
import { ConciliacionesSeparacionPanel } from './ConciliacionesSeparacionPanel';
import { ConciliacionIntegralPanel } from './ConciliacionIntegralPanel';
import { ReservasVencidasPanel } from './ReservasVencidasPanel';

const vistas = [
  { id: 'comprobantes', label: 'Todos los comprobantes', description: 'Consulta de comprobantes pendientes, aprobados y rechazados.' },
  { id: 'por_revisar', label: 'Por revisar', description: 'Comprobantes pendientes de aprobación o rechazo.' },
  { id: 'por_conciliar', label: 'Por conciliar', description: 'Pagos confirmados que todavía requieren registrar el ingreso en su cuenta receptora.' },
  { id: 'conciliadas', label: 'Conciliadas', description: 'Pagos con un movimiento financiero registrado. Las cuentas de demostración se identifican por separado.' },
  { id: 'vencidas', label: 'Vencidas', description: 'Reservas fuera de plazo y situación de los importes recibidos.' },
  { id: 'incidencias', label: 'Incidencias', description: 'Pagos que el proceso de conciliación identifica como pendientes de revisión.' },
] as const;
type Vista = typeof vistas[number]['id'];

/** Un punto de entrada para las operaciones de separación, sin alterar sus permisos ni sus reglas SQL. */
export function SeparacionesFinanzasPanel() {
  const [vista, setVista] = useState<Vista>('comprobantes');
  const activa = vistas.find(v => v.id === vista)!;
  return <div className="min-w-0 space-y-4">
    <Card>
      <CardHeader title="Control financiero de separaciones" description="Revisa comprobantes, registra la recepción del dinero y consulta las reservas vencidas desde una sola sección." />
      <div className="space-y-3 px-5 py-4">
        <div className="flex flex-wrap gap-2" role="group" aria-label="Tareas de separaciones">
          {vistas.map(v => <button key={v.id} type="button" aria-pressed={vista === v.id}
            onClick={() => setVista(v.id)}
            className={'rounded-md border px-3 py-2 text-xs font-medium ' +
              (vista === v.id ? 'border-brand-900 bg-brand-900 text-white' : 'border-brand-200 bg-white text-brand-700 hover:bg-brand-50')}>
            {v.label}
          </button>)}
        </div>
        <p className="text-sm text-brand-600">{activa.description}</p>
        {vista !== 'vencidas' && <p className="text-xs text-brand-500">Confirma el cobro una vez verificado el ingreso. Por conciliar conserva los pagos anteriores todavía sin movimiento. Una reserva vencida no se reactiva al conciliar.</p>}
      </div>
    </Card>
    {vista === 'por_revisar' && <SeparacionVouchersPanel key={vista} estadoInicial="PENDIENTE" fijarEstado />}
    {vista === 'comprobantes' && <SeparacionVouchersPanel key={vista} estadoInicial="TODOS" />}
    {vista === 'por_conciliar' && <ConciliacionesSeparacionPanel key={vista} estadoInicial="PENDIENTE" fijarEstado />}
    {vista === 'conciliadas' && <ConciliacionesSeparacionPanel key={vista} estadoInicial="CONCILIADO" fijarEstado />}
    {vista === 'incidencias' && <><ConciliacionesSeparacionPanel key={vista} estadoInicial="REQUIERE_REVISION" fijarEstado /><ConciliacionIntegralPanel ambito="SEPARACION"/></>}
    {vista === 'vencidas' && <ReservasVencidasPanel />}
  </div>;
}

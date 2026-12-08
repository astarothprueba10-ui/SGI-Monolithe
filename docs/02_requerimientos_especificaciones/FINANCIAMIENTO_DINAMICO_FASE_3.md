# Financiamiento dinamico — fase 3: infraestructura privada

Migracion 226. Rama Portal-Cliente. Relacionada con #33, #37 y #40.

## Alcance y decisiones
Se crean cuatro tablas en sgi_finanzas_privado: politica versionada, solicitudes con UUID e intencion, extension de versiones del plan y eventos auditables. No se cambia ninguna fila ni restriccion de los planes existentes. El capital de apertura de una version futura se almacena en la extension; las consultas existentes deberan adaptarse antes de crear una version nueva. Se conserva el precio, la inicial y la reserva originales. La unicidad de plan vigente existente sigue intacta. Una liquidacion no necesita una nueva version de cuotas vacias.

Se bloquea el acceso directo para roles de aplicacion, anon, authenticated y service_role. RLS sin politicas de acceso; no se expone RPC. El flujo real no esta habilitado. La tabla de eventos soporta trazabilidad, pero las RPC futuras deben garantizar transiciones, inmutabilidad, titularidad, bloqueos por venta, conciliacion, enlace al pago y eventos atomicos. Los estados SUSTITUIDO y el concepto AMORTIZACION_CAPITAL no se agregan a catalogos publicos hasta adaptar las dependencias (cartera, anulaciones, alertas, conciliacion y reportes). La extension no sustituye esas integraciones.

## Politica propuesta (BORRADOR)
- El derecho al prepago total/parcial y reduccion de intereses sin penalidad se reconoce en Ley 29571, arts. 77.3 y 86. No copiar umbrales bancarios automaticamente. https://busquedas.elperuano.pe/dispositivo/NL/538113-1
- Devengo candidato: capital * tasa periodica contractual exacta * dias transcurridos / dias del periodo contractual; redondeo al final a dos decimales HALF_UP. Ejemplo: S/25000 al 10% nominal anual, 15 de 31 dias, S/100.81. No implica que la ley prescriba esa convencion. Confirmar con contrato/asesoria, incluidos periodos irregulares.
- Fecha efectiva: abono bancario verificado, no fecha de revision. Si cambia la base desde simulacion, recalcular y registrar nueva conformidad cuando corresponda. No aplicar automaticamente si existen aplicaciones posteriores incompatibles.
- Propuesta de imputacion: desglosar obligaciones vencidas e interes devengado sin doble cobro; aplicar excedente autorizado a capital. La prioridad exacta dentro de vencidos, mora y gastos se debe definir por contrato/normativa; no capitalizar intereses implicitamente. Si existen cuotas adelantadas o parciales, reconciliar sus componentes primero; nunca descontar una cuota completa como capital.
- Mantener vencimientos y tasa del contrato. Redondeo al centimo y ajuste de ultima cuota; tolerancia de un centimo por periodo para reduccion de plazo es provisional. Liquidacion total: principal mas devengo y otros conceptos exigibles autorizados, sin interes futuro ni penalidad de prepago.
- Sin politica aprobada y RPC transaccional no se permite habilitar el flujo. Gestionar solicitudes de prepago de clientes por el procedimiento manual autorizado mientras se termina el software; no se niega el derecho legal.
- Reversion: comprobar pagos posteriores; no reactivar un plan anterior a ciegas. Los intereses futuros eliminados no son egreso ni devolucion.

## Verificacion
database/tests/prepago_infraestructura_226_readonly.sql contiene comprobaciones de RLS, permisos y devengo. Pendiente de integrar pruebas de transiciones y ejecucion atomica. No se modifican endpoints, UI, catalogos de negocio ni registros financieros; sin despliegue.

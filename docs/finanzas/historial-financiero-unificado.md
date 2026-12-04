# Historial financiero unificado y avisos de anulación

Migraciones 211 y 212. Aplicar únicamente con autorización y después de 210.

## Criterios
- El cobro confirmado permanece registrado; la devolución acreditada es un egreso independiente. Una retención no crea otro ingreso.
- Las situaciones de liquidación se calculan por expediente. Los pagos agrupados muestran liquidación asociada; no se asigna arbitrariamente una devolución a cada pago.
- El historial conserva declaraciones no conciliadas, pero no las suma como efectivo confirmado. El flujo neto es la diferencia de cobros confirmados y egresos confirmados de los filtros. No es saldo bancario ni conciliación de caja.
- El endpoint anterior de historial de cobros se conserva. El nuevo historial utiliza /crm/finanzas/historial-financiero, con finance.view.
- El egreso se obtiene de fin_movimientos. El voucher usa el endpoint de evidencia existente, con autorización de Anulaciones; no se expone ruta de storage.
- Avisos derivados de cierres ejecutados en los últimos 30 días, claves estables por expediente. El aviso de lote solo se publica si la última transición de disponibilidad coincide con el cierre. No contiene datos de clientes. El aviso de cliente corresponde al asesor principal de venta o al asesor de la asignación vigente de la separación, con su alcance de cartera.

## Verificación local
1. Aplicar migraciones autorizadas; compilar core-service y backoffice. Ejecutar desde apps/backoffice: node --test tests/historialFinancieroUnificado.test.cjs.
2. Entrar a Finanzas: historial predeterminado; comprobar Ingresos > Separaciones, Ventas y Cuotas.
3. Buscar ALM-L001 (caso ya ejecutado ANU-000025): ingreso 300, egreso 300, flujo neto 0, liquidación Devuelto, cuenta BBVA - Cobranzas. Abrir el egreso y su evidencia con usuario autorizado. No repetir la devolución.
4. Seleccionar Egresos: un solo movimiento para ese caso. Verificar filtros por cuenta, fecha, moneda, estado, proyecto, concepto y paginación.
5. Con datos de prueba aislados, validar devolución parcial (300/200/100), retención total (300/0/300), sin pago (0/0/0), y pago inválido (no se contabiliza como efectivo). Repetir venta contado, financiada y separación agrupada.
6. Verificar campana con asesor responsable y otro asesor: ambos ven disponibilidad si tienen lots.view; solo responsable ve operación del cliente. Verificar lectura persistida, re-reserva y ausencia de alertas privadas para usuarios sin alcance.
7. Verificar 403 del endpoint con rol sin finance.view, 403 de evidencia fuera de alcance y que los roles públicos no ejecuten funciones privadas.
8. Verificar que no se dupliquen movimientos al actualizar la pantalla, reingresar o cambiar filtros.

## Pendientes de otro sprint
Liquidación y pago de comisiones, sueldos y otros egresos; el historial ya admite categorías de egreso existentes. Conciliación histórica de movimientos de caja faltantes frente a pagos confirmados anteriores, sin backfill automático.

## Ajuste de período global (213)
- El resumen y los gráficos usan el período CRM (mes inicial), con fecha de confirmación para dinero confirmado y fecha de operación para estados no confirmados. Las tablas tienen filtros propios, muestran todas las monedas y no suman importes entre monedas. La moneda de resumen no altera la tabla.
- Orden por día de operación en Lima y, para el mismo día, hora de confirmación/registro, ambos descendentes, antes de paginar. Se conserva la fecha de operación del comprobante.
- La vista Ingresos incluye gráficos globales y tres tarjetas de navegación; no cambia los formularios de cobro ni de cuentas.
- Aplicar 213 solo con autorización. La función v1 continúa disponible para versiones previas del backend.

## 214 — Gráficos y exportación
Se preservan todas las fórmulas del resumen de 213. El KPI Pagos anulados sigue pendiente de decisión. Los gráficos de cuentas usan movimientos confirmados asociados al pago y el faltante se muestra como pendiente de conciliación. Las ventas del gráfico incluyen cobros de inicial, contado y cuotas, sin duplicar separaciones. Las categorías futuras de comisiones y sueldos deben alinearse con el mapeo de fuentes. El Excel exporta el período global completo por sección y moneda, no la página visible ni los filtros de tabla; contiene índice con hipervínculos, resúmenes, evolución, desgloses y detalle filtrable. No incluye gráficos nativos editables. Aplicar 214 solo con autorización.

## 215 — Rechazo documental y ajustes de presentación
El estado técnico ANULADO se conserva. La presentación RECHAZADO exige voucher rechazado, pago no confirmado y ausencia de movimiento confirmado. Los demás estados técnicos anulados se muestran Sin efecto, sin alterar liquidaciones comerciales. El resumen incorpora rechazado sin modificar anulado, confirmado, registrado, egresos ni neto. El reporte se limita a PEN en UI, conservando función multimoneda. La torta utiliza porcentajes dentro de las porciones y leyenda completa. No se modifican procedimientos de rechazo.

### Auditoría de flujos
- Separación individual pendiente: rechazar cancela la reserva y libera el lote bajo bloqueos y sin venta en curso. Reserva vencida: no reactiva ni modifica lote. Separación agrupada: requiere revisión, no libera automáticamente.
- Venta: revisión documental rechazada/observada mantiene venta, cobro pendiente y lote; el desglose pasa a OBSERVADO. Cancelar venta pendiente es una acción independiente con guardas de dinero confirmado y contrato. La venta con dinero requiere resolución financiera.
- Inicial y cuota: rechazo invalida pago no confirmado, no aplica saldo ni libera lote. Cobro agrupado excluye pagos anulados de bloqueo de saldos. Pendiente de prueba funcional aislada de cada rama.

# Subsanaciones comerciales — entregas 216 y 217

## Implementado en código, pendiente de aplicación y pruebas
- Clasificación visible sin cambiar los catálogos técnicos; estados de anulación unificados, vencimiento conserva leyenda, rechazo individual histórico identificado por evidencia de revisión y transición del lote.
- Bandeja de observaciones activas: venta y separación agrupada, filtros por operación, proyecto, asesor y fecha de operación. Recupera el expediente existente, usa componentes de subsanación existentes, no el formulario de alta.
- Avisos de ventas observadas, subsanaciones recibidas, rechazo de venta y disponibilidad, y comprobantes de financiación rechazados; alcance de cartera y permisos.
- Rechazo definitivo desde detalle financiero solo para venta pendiente sin cobro válido registrado, sin evidencia aprobada, contrato pendiente de firma, sin actividad de plan y sin reserva agrupada. Cierre usa guardas del procedimiento previo; no elimina archivos, no modifica cobros confirmados y conserva estado técnico ANULADA con registro explícito de rechazo.
- Portal: motivo exacto, enlace al nuevo formulario con compra/cuota elegibles, campos financieros y archivo vacíos. No significa transferir otra vez. Las alertas de rechazo desaparecen cuando ya no queda saldo elegible; se conserva el historial.

## Pendiente
- Historial de bandeja por ciclo/estado y vínculo durable de reintentos de cuota.
- Revisión de autoaprobación por usuario que subsanó en todas las rutas; aprobación y rechazo de separación agrupada con liberación parcial.
- Rechazo de ventas con pagos registrados no confirmados requiere tratamiento específico, no habilitarlo automáticamente.
- Verificar compilación y pruebas integrales en ambiente aislado. No ejecutar rechazos sobre ventas reales para probar.
- Auditoría matemática integral de KPIs permanece pendiente; no se altera fórmula de migración 215.

## Migraciones
216, 217 y 218 en ese orden, solo con autorización. No aplicar en producción hasta pruebas y aprobación.

## 218 — Separaciones individuales
Se permite observar un comprobante pendiente con motivo obligatorio, sin invalidar el pago ni liberar el lote. La subsanación usa el almacenamiento privado existente y una nueva versión del voucher. El plazo no se amplía; al vencimiento aplica la revisión financiera de reservas vencidas. Los comprobantes sustituidos quedan inactivos y no se pueden aprobar. Se incorporan avisos de observación/subsanación de separaciones individuales y agrupadas. El grupo conserva su regla técnica de rechazo de abono; no se implementa rechazo definitivo de toda la agrupación.

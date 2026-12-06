# Flujo operativo de amortización — INC-006 a INC-012
- Finanzas deja de consultar el listado de planes activos y el simulador en la bandeja. El asesor conserva su simulador en Ventas y Financiamiento.
- Bandeja de comprobantes persistidos (último intento recibido por solicitud, indicadores globales y máximo 100 filas). Una evidencia VERIFICADA no equivale a una ejecución APLICADA. Una rectificación se distingue de un rechazo o devolución.
- Consultas informativas separadas; no se presentan como comprobantes ni ingresos. Portal conserva simulación y atención, con mensaje de que no se autoriza depósito.
- 245: lectura privada con permiso finance.view y corrección de conciliación inicial/reserva/pagos. Sin cambios de saldos ni nuevos permisos de escritura.
- Pendiente: integrar cotización y conformidad, selección de medio/cuenta, comprobante privado específico, revisión/observación/subsanación, aplicación atómica, historial/avisos monetarios; validar con fixtures completos y Storage aislado. No abrir gates ni aprobar política compartida. La interfaz de operaciones es de consulta, no afirma que la ejecución esté integrada.
- Pruebas pendientes de navegador y caso positivo con contrato y cronograma conciliados. No merge ni despliegue.

## Integración candidata 246
Se conectan las rutas y controles de cotización por cantidad (servidor deriva el abono del plan), conformidad, archivo privado, observación, subsanación, rechazo definitivo y aprobación en una única transacción con el aplicador. Los controles de escritura comprueban tanto el gate SQL como la política aprobada; no se activa ninguno en 246. Portal y Backoffice leen estados persistidos y no modifican el saldo localmente. El flujo de atención permanece independiente.
Pendientes de validación: fixture positivo en base desechable con Storage real, vigencia/recotización ante fecha bancaria distinta, métodos/cuentas comunicados al comprador por canal autorizado, concurrencia con cobros legados, idempotencia en fallos de red y notificaciones monetarias definitivas. No aprobar política ni activar gates. La infraestructura local actual restringe Storage a HTTPS de Supabase; no relajar globalmente el validador para probar.

## Recorrido simplificado
Pagos y vouchers centraliza la elección del tipo de pago, simulación de capital y envío de comprobante. Continuar al pago obtiene y acepta la propuesta en Core sin consulta previa a Finanzas. Cronograma solo muestra obligaciones y link de pago. Se ocultan consultas informativas (se conservan registros históricos). Los gates SQL existentes no cambian. Adelanto usa el destino de cuota regular futura por separado; no admite todavía un voucher multicuota desde el portal.

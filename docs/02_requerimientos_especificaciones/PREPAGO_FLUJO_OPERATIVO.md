# Flujo operativo de amortización — INC-006 a INC-012
- Finanzas deja de consultar el listado de planes activos y el simulador en la bandeja. El asesor conserva su simulador en Ventas y Financiamiento.
- Bandeja de comprobantes persistidos (último intento recibido por solicitud, indicadores globales y máximo 100 filas). Una evidencia VERIFICADA no equivale a una ejecución APLICADA. Una rectificación se distingue de un rechazo o devolución.
- Consultas informativas separadas; no se presentan como comprobantes ni ingresos. Portal conserva simulación y atención, con mensaje de que no se autoriza depósito.
- 245: lectura privada con permiso finance.view y corrección de conciliación inicial/reserva/pagos. Sin cambios de saldos ni nuevos permisos de escritura.
- Pendiente: integrar cotización y conformidad, selección de medio/cuenta, comprobante privado específico, revisión/observación/subsanación, aplicación atómica, historial/avisos monetarios; validar con fixtures completos y Storage aislado. No abrir gates ni aprobar política compartida. La interfaz de operaciones es de consulta, no afirma que la ejecución esté integrada.
- Pruebas pendientes de navegador y caso positivo con contrato y cronograma conciliados. No merge ni despliegue.

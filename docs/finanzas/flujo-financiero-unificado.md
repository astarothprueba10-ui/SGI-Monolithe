# Finanzas — reorganización y confirmación automática
- Cuatro pestañas principales: Historial, Separaciones, Ventas, Cuotas.
- Cuentas receptoras en Financiamiento y pagos, conservando permisos vigentes.
- Incidencias generales y recuperación histórica/reversión disponibles bajo Historial, no como tarea ordinaria.
- Separaciones: la nueva confirmación con cuenta real combina revisión y conciliación; se preserva el flujo de conciliación de cobros históricos. Ventas: conserva revisión documental y conciliación por comprobante; la conciliación de inicial de venta ya aplica su importe.
- Cuotas e iniciales adicionales: elegir cuenta real compatible y confirmar el ingreso; una función transaccional reutiliza revisión, aplicación y auditoría existentes, crea movimiento por la categoría correspondiente y rechaza inconsistencias. La aplicación no se repite al reintentar.
- No se migran ni se aplican automáticamente cobros anteriores. Los excedentes, distribución entre múltiples cuotas, cobros sin destino y reversiones contables completas necesitan políticas explícitas y pruebas separadas. El flujo anterior de revisión sin cuenta permanece por compatibilidad con clientes antiguos; el nuevo backoffice usa confirmación con cuenta.
- Antes de aprobar: aplicar migraciones 180 y 181 autorizadas, ejecutar pruebas locales y verificar roles, cuentas reales, pagos exactos/parciales, reintento, error de cuenta, rechazo, concurrencia y actualización del portal. No probar con dinero real.

Las incidencias de cada concepto se filtran antes de paginar; la vista general conserva los hallazgos históricos y recuperaciones. La creación de cuentas existente solo permite bancos; las cajas y billeteras reales requieren una ampliación de configuración antes de operar dichos medios.

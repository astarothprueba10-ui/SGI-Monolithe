# Fase 4B.2A — proyeccion fechada, sin ejecucion monetaria

Migracion 229. Nueva funcion matematica aislada y RPC de lectura; POST /api/core/portal-cliente/prepagos/proyectar-fecha recibe idVenta, modalidad y abonoCapital neto (omitir para liquidacion total). Fecha de consulta en America/Lima, no fecha bancaria verificada. Reutiliza autorizacion y restricciones de 227. Tasa, fechas y saldos del contrato, no del navegador.

Separa interes devengado hasta corte y primer periodo futuro fraccionario. Para reducir cuota calcula anualidad con descuento del primer periodo fraccionario y periodos siguientes completos; para reducir plazo conserva cuota aproximada, con tolerancia final provisional de un centimo por periodo. Liquidacion total calcula capital mas devengo sin cuotas nuevas. Ahorro = interes futuro original menos devengo y nuevo interes futuro; no incluye mora, gastos, vencidos o pagos parciales (se derivan a atencion). El monto de deposito es REFERENCIAL, no orden de pago. El metodo no constituye aprobacion contractual. La fecha bancaria efectiva de un pago debe verificarse y recalcularse antes de aplicar. No crear voucher con este resultado.

La funcion matematica SQL reproduce los casos Java de inicio de periodo; mantener pruebas de paridad para evitar divergencia. No se altera motor Java existente. Politica sigue BORRADOR; no se habilita conformidad vinculante, carga de voucher, conciliacion, sustitucion de plan ni reversion. Contratos historicos deben contar con evidencia de tasa y reglas firmadas, no inferida del cronograma; 228 permite atencion mientras tanto. No modificar pagos ni planes existentes.

Pruebas en database/tests/prepago_proyeccion_fecha_229_pg_test.sql. Compilacion Maven y prueba positiva HTTP quedan pendientes. Sin PR, merge ni despliegue.

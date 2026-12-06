# Correcciones funcionales de prepago
INC-001: retirar aviso general repetido de Finanzas. INC-002: quitar tarjeta técnica de regularización; conservar diagnóstico y bloqueos de servidor.
INC-003: selector de cantidad de próximas cuotas futuras completas. El total de los importes registrados es referencia de capital para reducción de cuota/plazo; no se marcan como pagadas. El adelanto de cuotas se muestra separado y remite al flujo regular de cobro/comprobante. Liquidación total calcula el saldo, sin importe libre.
INC-004: usar avisos informativos azules.
INC-005: mensajes de elegibilidad comprensibles; no alterar datos históricos ni abrir gates. VTA-PND-2026-000028: inicial pendiente 5000 y sin condiciones verificables. Se requiere formalizar y conciliar una venta con snapshot para probar proyección positiva.
Los endpoints de simulación y atención conservan su contrato numérico de solo estimación; el selector no habilita transacciones monetarias. La selección múltiple de comprobantes en Portal Cliente no se incorpora a este cambio.
Validación pendiente: navegador, coincidencia entre Portal y Backoffice y venta elegible. No desplegar.

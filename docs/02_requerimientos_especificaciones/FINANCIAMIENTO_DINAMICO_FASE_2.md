# Financiamiento dinámico — motor puro (fase 2)

Rama Portal-Cliente. Relacionado con #33, #37 y #40. Complementa FINANCIAMIENTO_DINAMICO_FASE_1.md.

## Alcance

MotorAmortizacionAnticipada en Core Service, Java 21, sin persistencia ni endpoints. Opera sobre capital conciliado y abono neto destinado exclusivamente a principal, tasa periódica contractual expresada como fracción y fechas pendientes suministradas por el llamador. No calcula mora, imputación, interés devengado entre fechas, disponibilidad del voucher, titularidad ni autorización. La liquidación devuelve cero principal futuro, no el importe bruto que debe pagar el cliente.

Reduce plazo conservando aproximadamente la cuota, reduce cuota conservando fechas y liquida totalmente el principal. Usa BigDecimal, redondeo HALF_UP a céntimos, ajuste de última cuota y fechas originales. Para reducir plazo permite en la última cuota, como máximo, una diferencia positiva de un céntimo por periodo original para absorber redondeos; política técnica provisional, no contractual. Rechaza saldos que no permiten cuotas positivas o importes incompatibles con la modalidad. No admite más de 36 vencimientos, de acuerdo con el límite vigente. Las fechas deben representar periodos financieros mensuales normalizados; no infiere días de devengo a partir de ellas.

## Pruebas

MotorAmortizacionAnticipadaCasos ejecuta ocho grupos de casos con Java 21; MotorAmortizacionAnticipadaTest los integra en JUnit. Casos: reducción de plazo (8 cuotas futuras, 605.43 interés futuro), reducción de cuota (11 cuotas futuras, 832.20 interés futuro), tasa cero, liquidación total del capital, tasa distinta, entradas inválidas, anticipos consecutivos y fechas/redondeos. Ambos casos de referencia parten de 23010.43 de capital pendiente y 6593.70 de abono extraordinario; los 208.33 de interés de la primera cuota ya pagada quedan fuera de los intereses futuros. Verifica suma de capital, intereses, importes y saldo final cero.

Ejecutado localmente con javac -Xlint:all y el main de MotorAmortizacionAnticipadaCasos: ocho grupos aprobados. El entorno de ejecución no dispone de Maven, por lo que la ejecución completa de JUnit y regresión del servicio quedan pendientes.

## Próximos pasos

Validar política contractual de imputaciones, devengo y redondeo. Diseñar fuente autorizada de capital de apertura, versionamiento, estados y aplicaciones de amortización. Comparar escenarios desde el mismo corte para el ahorro; el motor devuelve el interés futuro, no el ahorro sin una línea base comparable. No activar pagos hasta validar integración transaccional, idempotencia, seguridad, reversiones y consistencia de las consultas históricas. Ninguna migración aplicada ni cambios en producción.

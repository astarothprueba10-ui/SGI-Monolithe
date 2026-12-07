# Política propuesta: pago anticipado en Monolithe
Estado: propuesta técnica, pendiente de validación contra contratos/hojas resumen y prueba integral de ejecución. No habilita dinero por sí sola.

## Fundamento
Ley 29571, art. 77.3(e), 86 y reglas para crédito no supervisado: el interés compensatorio se calcula sobre saldo insoluto, sin penalidad por prepago. Reglamento SBS 3274-2017 art. 29 como referencia técnica, no como atribución de supervisión bancaria.
- https://busquedas.elperuano.pe/dispositivo/NL/538113-1
- https://www.sbs.gob.pe/usuarios/aprende-con-la-sbs/durantelavigenciadelcredito

## Fórmulas
Usar tasa contractual registrada; si TNA nominal mensualizable, i=TNA/1200 (TNA expresada en porcentaje). Si TEA, i=(1+TEA/100)^(1/12)-1. No intercambiar tasas.
Para contratos de sistema francés con prorrata lineal por días del período pactado, interés devengado D=redondear(C*i*d/Dperiodo,2). Interés futuro sobre nuevo capital C-A; calcular anualidad según fracción del primer período y cuotas restantes. Redondear a céntimos y ajustar última cuota. No aplicar descuento arbitrario.
Reducir plazo conserva cuota de referencia (última ajustable); reducir cuota conserva fechas y número de mensualidades restantes. Liquidación exige capital + interés efectivamente devengado pendiente y otras obligaciones legítimas vencidas, sin interés futuro.
El ahorro se obtiene comparando flujos pendientes sobre la misma fecha y base: intereses futuros previos menos intereses futuros nuevos. No confundir capital con ahorro.
La fecha bancaria verificada, no la fecha de revisión, rige el cálculo. Si cambió la fecha o el monto, recotizar/conciliar antes de aplicar, no cobrar doble.
Selección de cuotas es acceso rápido; se requiere opción para monto parcial libre y constancia de elección. Cuotas adelantadas ya pagadas: separar capital aplicado e interés anticipado. No duplicar devengo ni devolver/compensar intereses sin reconstruir el contrato y determinar el tratamiento pactado compatible con ley. Si existen pagos en revisión, la estimación debe declarar el supuesto y no ordenar depósito por ese importe. Debe existir vía de atención para ejercer prepago aunque el autoservicio no pueda cotizar.
## Estado de implementación
257 permite revalidación a la fecha efectiva original de la cotización aunque la revisión ocurra después, si no hay cambios de saldo ni pagos posteriores. No convierte escenarios condicionales en cotizaciones monetarias. La política de ejecución permanece bloqueada hasta validar el flujo integral, anticipos históricos, mora, tasa y método contractual, concurrencia y conciliación.

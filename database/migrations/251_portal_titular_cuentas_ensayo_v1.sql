-- 251: actualizar el titular de las cuentas de ensayo explícitamente identificadas.
-- No modifica cuentas reales, números, CCI, permisos, saldos ni registros de pagos.
BEGIN;
UPDATE public.fin_cuentas_financieras
SET titular='Jorge Perez-Acuña Medina'
WHERE codigo IN ('FIXTURE-BCP-PEN','FIXTURE-BBVA-PEN','FIXTURE-NACION-PEN','FIXTURE-INTERBANK-PEN','FIXTURE-YAPE-PLIN-PEN')
 AND coalesce(observaciones,'') LIKE 'FIXTURE ENSAYO 190:%'
 AND titular='Titular sintético SIGI';
COMMIT;

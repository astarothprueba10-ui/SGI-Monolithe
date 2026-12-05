-- 191: permitir la auditoría de creación y desactivación de una misma cuenta.
-- Requiere 190. No altera registros, estados de cuenta, permisos ni MFA.
BEGIN;
-- Crear primero la nueva garantía; el índice anterior sigue protegiendo durante su construcción.
CREATE UNIQUE INDEX ux_fin_cuentas_receptoras_evento_v1
 ON public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,accion);
DROP INDEX public.ux_fin_cuentas_receptoras_alta_v1;
COMMIT;

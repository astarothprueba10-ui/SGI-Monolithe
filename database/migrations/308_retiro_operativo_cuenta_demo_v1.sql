-- 308: retirar la cuenta sintética de la operación sin borrar dinero confirmado ni referencias históricas.
BEGIN;
DO $$
DECLARE c record;
BEGIN
 SELECT id_cuenta_financiera INTO c FROM public.fin_cuentas_financieras WHERE codigo='DEMO-BANCO-PEN-01' AND nombre='SGI-Monolithe - Banco DEMO' FOR UPDATE;
 IF NOT FOUND THEN RETURN; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE id_cuenta=c.id_cuenta_financiera AND estado='PENDIENTE') THEN RAISE EXCEPTION 'Cuenta DEMO con operaciones pendientes; conciliar primero.'; END IF;
 UPDATE public.fin_cuentas_financieras SET activo=false,permite_ingresos=false,permite_egresos=false,fecha_actualizacion=now() WHERE id_cuenta_financiera=c.id_cuenta_financiera;
END $$;
COMMIT;

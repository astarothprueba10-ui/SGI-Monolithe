-- Verificación no destructiva: conserva saldo histórico y bloquea pagos activos.
DO $$
BEGIN
 IF has_function_privilege('anon','public.sp_portal_cliente_registrar_voucher_v1(bigint,uuid,character varying)','EXECUTE')
 THEN RAISE EXCEPTION 'Permiso público inesperado'; END IF;
 IF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c JOIN public.pag_pagos p USING(id_pago)
 JOIN public.cfg_estados_pago e USING(id_estado_pago)
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago AND pp.es_vigente
 WHERE e.codigo='REGISTRADO' AND sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(c.id_plan_pago,c.id_cuota,NULL::uuid) IS NOT NULL)
 THEN RAISE EXCEPTION 'Cuota con pago pendiente todavía disponible'; END IF;
 IF position('fn_fin_cuota_grupo_disponible_v2' IN pg_get_functiondef('public.sp_portal_cliente_registrar_voucher_v1(bigint,uuid,character varying)'::regprocedure))=0
 THEN RAISE EXCEPTION 'Falta protección al registrar'; END IF;
END $$;

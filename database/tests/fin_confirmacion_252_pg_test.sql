-- Regression guard independent of test fixture IDs.
DO $$ DECLARE def text; BEGIN
 SELECT pg_get_functiondef('sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(bigint,bigint,bigint,character varying)'::regprocedure) INTO def;
 IF position('pag_cargas_voucher_cuota carga USING(id_carga) WHERE carga.id_voucher=p_voucher' in def)=0 OR position('cuenta_receptora record' in def)=0 THEN RAISE EXCEPTION 'Regresion de alias de confirmacion'; END IF;
 IF position('CUENTA_DECLARADA_DISTINTA|' in def)=0 THEN RAISE EXCEPTION 'Falta validar la cuenta declarada'; END IF;
 IF has_function_privilege('anon','sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(bigint,bigint,bigint,character varying)','EXECUTE') THEN RAISE EXCEPTION 'Permiso inesperado'; END IF;
END $$;

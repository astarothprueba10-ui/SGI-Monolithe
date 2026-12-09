\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE p bigint; r jsonb; h date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 p:=(public.sp_crm_politica_retencion_borrador_crear_v1(1,h+1,5,'5% de gastos administrativos')->>'id')::bigint;
 PERFORM public.sp_crm_politica_retencion_aprobar_v1(1,p,'5% de gastos administrativos');
 r:=public.sp_crm_retencion_vigente_v1(3);
 IF r->>'tasa' IS NOT NULL THEN RAISE EXCEPTION 'Tasa futura visible como vigente'; END IF;
 BEGIN PERFORM public.sp_crm_retencion_vigente_v1(2);RAISE EXCEPTION 'Consulta no autorizada';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE;END IF;END;
 BEGIN PERFORM public.sp_crm_politica_retencion_borrador_crear_v1(1,h,5,'Sustento de ensayo');RAISE EXCEPTION 'Vigencia mismo día admitida';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DATOS_INVALIDOS|%' THEN RAISE;END IF;END;
 PERFORM public.sp_asesores_fin_cuenta_v1(1,1,true,'Cuenta principal');
 IF NOT (SELECT permite_egresos FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=1) THEN RAISE EXCEPTION 'Autorización no guardada';END IF;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_cuentas_eventos WHERE id_cuenta=1 AND motivo='Cuenta principal') THEN RAISE EXCEPTION 'Sin auditoría';END IF;
 IF (SELECT activo OR permite_ingresos OR permite_egresos FROM public.fin_cuentas_financieras WHERE codigo='DEMO-BANCO-PEN-01') IS DISTINCT FROM false THEN RAISE EXCEPTION 'DEMO sigue activa';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.fin_movimientos WHERE codigo='CI-DEMO' AND monto=500 AND id_cuenta_financiera=99) THEN RAISE EXCEPTION 'Se perdió movimiento histórico';END IF;
 BEGIN PERFORM public.sp_asesores_fin_cuenta_v1(1,99,true,'Cuenta de ensayo');RAISE EXCEPTION 'DEMO autorizada';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE;END IF;END;
 RAISE NOTICE 'OK: tasa, sustento breve, vigencia futura, autorización de cuenta y retiro operativo de DEMO.';
END $test$;
ROLLBACK;

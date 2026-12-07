-- 249: catálogo de ensayo solo por configuración del servidor, efectivo sin referencia.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuenta',c.id_cuenta_financiera,'nombre',c.nombre,
 'entidad',coalesce(c.entidad_financiera,c.nombre),'titular',CASE WHEN t.codigo='CAJA' THEN NULL ELSE c.titular END,
 'esEnsayo',c.codigo ILIKE 'FIXTURE-%','tipo',t.codigo,'numero',CASE WHEN t.codigo='CAJA' THEN NULL ELSE c.numero_cuenta END,
 'cci',CASE WHEN t.codigo='BANCO' THEN c.cci ELSE NULL END,'moneda',m.codigo,'metodos',mp.ids)
 ORDER BY t.codigo,c.nombre,c.id_cuenta_financiera),'[]'::jsonb)
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 JOIN public.cfg_monedas m USING(id_moneda)
 JOIN LATERAL (SELECT jsonb_agg(k.id_metodo_pago ORDER BY k.id_metodo_pago) ids FROM public.cfg_metodos_pago k
 WHERE sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(c.id_cuenta_financiera,c.id_moneda,k.id_metodo_pago)) mp ON mp.ids IS NOT NULL
 WHERE c.activo AND c.permite_ingresos AND c.fecha_cierre IS NULL AND m.codigo='PEN'
 AND c.codigo NOT ILIKE 'DEMO-%' AND (c.codigo NOT ILIKE 'FIXTURE-%' OR (current_setting('sgi.portal_cuentas_ensayo',true)='on' AND c.codigo IN ('FIXTURE-BCP-PEN','FIXTURE-BBVA-PEN','FIXTURE-NACION-PEN','FIXTURE-INTERBANK-PEN','FIXTURE-YAPE-PLIN-PEN') AND coalesce(c.observaciones,'') LIKE 'FIXTURE ENSAYO 190:%'))
 AND (t.codigo='CAJA' OR (t.codigo='BANCO' AND c.numero_cuenta ~ '^[0-9]{8,30}$' AND nullif(btrim(c.titular),'') IS NOT NULL)
 OR (t.codigo='BILLETERA_DIGITAL' AND c.numero_cuenta ~ '^9[0-9]{8}$' AND nullif(btrim(c.titular),'') IS NOT NULL))
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_cuenta_v1(p_actor bigint, p_venta bigint, p_destino character varying, p_cuota bigint, p_monto numeric, p_metodo integer, p_fecha date, p_numero character varying, p_nombre character varying, p_mime character varying, p_bytes bigint, p_cuenta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r jsonb; v_carga uuid; v_moneda integer;
BEGIN
 IF EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo AND codigo='EFECTIVO') AND nullif(btrim(p_numero),'') IS NOT NULL THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|El efectivo no tiene número de operación.'; END IF;
 IF p_cuenta IS NULL THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Seleccione la cuenta receptora.'; END IF;
 -- La función anterior valida identidad, pertenencia, saldo, MIME y bloquea la cuota.
 r:=public.sp_portal_cliente_preparar_voucher_v1(p_actor,p_venta,p_destino,p_cuota,p_monto,p_metodo,p_fecha,p_numero,p_nombre,p_mime,p_bytes);
 v_carga:=(r->>'idCarga')::uuid;
 IF p_destino='CUOTA' AND p_monto IS DISTINCT FROM (r->>'saldoDestino')::numeric THEN
 RAISE EXCEPTION 'PORTAL_MONTO_INVALIDO|El importe debe coincidir con el saldo de la cuota.'; END IF;
 IF p_destino='CUOTA' THEN
 SELECT pp.id_moneda INTO STRICT v_moneda FROM public.pag_cargas_voucher_cuota c JOIN public.pag_planes_pago pp USING(id_plan_pago) WHERE c.id_carga=v_carga;
 PERFORM sgi_finanzas_privado.fn_portal_cuenta_receptora_validar_v1(p_cuenta,v_moneda,p_metodo);
 UPDATE public.pag_cargas_voucher_cuota SET id_cuenta_declarada=p_cuenta WHERE id_carga=v_carga;
 ELSE
 SELECT pp.id_moneda INTO STRICT v_moneda FROM public.pag_cargas_voucher_inicial_v1 c JOIN public.pag_planes_pago pp USING(id_plan_pago) WHERE c.id_carga=v_carga;
 PERFORM sgi_finanzas_privado.fn_portal_cuenta_receptora_validar_v1(p_cuenta,v_moneda,p_metodo);
 UPDATE public.pag_cargas_voucher_inicial_v1 SET id_cuenta_declarada=p_cuenta WHERE id_carga=v_carga;
 END IF;
 RETURN r;
END $function$;
COMMIT;

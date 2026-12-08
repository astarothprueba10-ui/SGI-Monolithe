BEGIN;
-- Solo el plano referencial registrado de un proyecto vinculado al cliente.
-- No devuelve rutas, datos de compradores, precios ni estado comercial de otros lotes.
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_plano_v1(p_actor bigint,p_proyecto bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE v_doc jsonb; v_elementos jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_portal_cliente_lotes_contratos_v1(p_actor)->'items') o
 WHERE (o->'proyecto'->>'idProyecto')::bigint=p_proyecto AND o->>'estadoVenta' IN ('PENDIENTE','CONFIRMADA','CONTRATADA','COMPLETADA')) THEN
 RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Proyecto no disponible para la cuenta.'; END IF;
 SELECT documento INTO v_doc FROM public.inm_planos_svg_proyecto WHERE id_proyecto=p_proyecto;
 IF v_doc IS NULL OR jsonb_typeof(v_doc->'viewBox') IS DISTINCT FROM 'array' OR jsonb_typeof(v_doc->'elementos') IS DISTINCT FROM 'array' THEN
 RETURN jsonb_build_object('disponible',false); END IF;
 IF jsonb_array_length(v_doc->'viewBox')<>4 OR jsonb_array_length(v_doc->'elementos')>4000 OR octet_length(v_doc::text)>1500000 THEN
 RETURN jsonb_build_object('disponible',false); END IF;
 -- Proyección de atributos geométricos, sin texto libre, colores de disponibilidad ni HTML.
 SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',e->>'tipo','codigoLote',CASE WHEN e->>'tipo'='polygon' AND e->>'codigoLote' ~ '^[A-Za-z0-9_-]{1,80}$' THEN e->>'codigoLote' END,
 'atributos',(SELECT coalesce(jsonb_object_agg(k,value),'{}'::jsonb) FROM jsonb_each(e->'atributos') AS a(k,value)
 WHERE k IN ('x','y','width','height','cx','cy','r','d','points') AND jsonb_typeof(value) IN ('string','number'))) ORDER BY ord),'[]'::jsonb)
 INTO v_elementos FROM jsonb_array_elements(v_doc->'elementos') WITH ORDINALITY AS z(e,ord)
 WHERE e->>'tipo' IN ('rect','path','polygon','circle') AND jsonb_typeof(e->'atributos')='object';
 RETURN jsonb_build_object('disponible',true,'viewBox',v_doc->'viewBox','elementos',v_elementos,'referencial',true);
END $fn$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_plano_v1(bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_plano_v1(bigint,bigint) TO sgi_backend_user,sigi_app_user;
COMMIT;

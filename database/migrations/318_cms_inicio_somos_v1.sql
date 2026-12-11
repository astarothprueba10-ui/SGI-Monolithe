-- Incorpora a CMS el texto institucional REAL que ya se muestra en Home.tsx.
-- Es una importación de contenido existente, no una publicación editorial ni datos de prueba.
BEGIN;
DO $$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM public.cms_paginas WHERE codigo='INICIO' AND activo IS TRUE)
 OR NOT EXISTS (SELECT 1 FROM public.cfg_tipos_seccion WHERE codigo='TEXTO') THEN
  RAISE EXCEPTION 'Falta la página INICIO o el tipo TEXTO';
 END IF;
END $$;
INSERT INTO public.cms_secciones(id_pagina,id_tipo_seccion,codigo,titulo,subtitulo,contenido,orden,visible,activo)
SELECT p.id_pagina,t.id_tipo_seccion,'INICIO_SOMOS',
 'Más que terrenos,','construimos oportunidades.',
 'Somos una empresa inmobiliaria orientada a familias e inversionistas que buscan dar el siguiente paso hacia un patrimonio propio. Nuestra visión es acercarte a proyectos inmobiliarios mediante información clara, atención humana y herramientas que te permitan decidir con confianza.',4,true,true
FROM public.cms_paginas p CROSS JOIN public.cfg_tipos_seccion t
WHERE p.codigo='INICIO' AND p.activo IS TRUE AND t.codigo='TEXTO'
ON CONFLICT (id_pagina,codigo) DO NOTHING;
-- Mantiene los permisos por columna existentes. Solo autoriza esta sección de Inicio.
DROP POLICY IF EXISTS cms_backend_upd_inicio_somos ON public.cms_secciones;
CREATE POLICY cms_backend_upd_inicio_somos ON public.cms_secciones
 FOR UPDATE TO sigi_cms_user
 USING (codigo='INICIO_SOMOS' AND activo IS TRUE AND visible IS TRUE AND id_pagina IN (SELECT p.id_pagina FROM public.cms_paginas p WHERE p.codigo='INICIO' AND p.activo IS TRUE))
 WITH CHECK (codigo='INICIO_SOMOS' AND activo IS TRUE AND visible IS TRUE AND id_pagina IN (SELECT p.id_pagina FROM public.cms_paginas p WHERE p.codigo='INICIO' AND p.activo IS TRUE));
COMMIT;

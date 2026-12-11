export type EditorialGroup = 'somos' | 'valores' | 'nosotros' | 'contacto' | 'configuracion';
export interface EditorialSection {code:string;group:EditorialGroup;label:string;labels:string[];optional:boolean;urls:string[]}
export const editorialSections: EditorialSection[] = [
  {code:'CONTACTO_ENLACES',group:'contacto',label:'Enlace oficial de WhatsApp',labels:['URL HTTPS de WhatsApp','Campo reservado','Campo reservado'],optional:true,urls:['titulo']},
  {
    "code": "INICIO_SOMOS",
    "group": "somos",
    "label": "Somos MONOLITHE",
    "labels": [
      "Título principal",
      "Frase resaltada",
      "Presentación institucional"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "INICIO_VALOR_1",
    "group": "valores",
    "label": "Propuesta 1",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "INICIO_VALOR_2",
    "group": "valores",
    "label": "Propuesta 2",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "INICIO_VALOR_3",
    "group": "valores",
    "label": "Propuesta 3",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "INICIO_VALOR_4",
    "group": "valores",
    "label": "Propuesta 4",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "NOSOTROS_PORTADA",
    "group": "nosotros",
    "label": "Portada",
    "labels": [
      "Título",
      "Frase resaltada",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_QUIENES",
    "group": "nosotros",
    "label": "Quiénes somos",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_HISTORIA",
    "group": "nosotros",
    "label": "Introducción a la historia",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_MISION",
    "group": "nosotros",
    "label": "Misión",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_VISION",
    "group": "nosotros",
    "label": "Visión",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_VALORES",
    "group": "nosotros",
    "label": "Introducción a los valores",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_VALOR_1",
    "group": "nosotros",
    "label": "Valor 1",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "NOSOTROS_VALOR_2",
    "group": "nosotros",
    "label": "Valor 2",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "NOSOTROS_VALOR_3",
    "group": "nosotros",
    "label": "Valor 3",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "NOSOTROS_VALOR_4",
    "group": "nosotros",
    "label": "Valor 4",
    "labels": [
      "Título",
      "Subtítulo (no se muestra)",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "NOSOTROS_HITO_1",
    "group": "nosotros",
    "label": "Hito 1",
    "labels": [
      "Título",
      "Periodo",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_HITO_2",
    "group": "nosotros",
    "label": "Hito 2",
    "labels": [
      "Título",
      "Periodo",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_HITO_3",
    "group": "nosotros",
    "label": "Hito 3",
    "labels": [
      "Título",
      "Periodo",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "NOSOTROS_HITO_4",
    "group": "nosotros",
    "label": "Hito 4",
    "labels": [
      "Título",
      "Periodo",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "CONTACTO_PORTADA",
    "group": "contacto",
    "label": "Portada de contacto",
    "labels": [
      "Título",
      "Etiqueta",
      "Descripción"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "CONTACTO_CANALES",
    "group": "contacto",
    "label": "Canales de atención",
    "labels": [
      "Teléfono",
      "WhatsApp",
      "Correo"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "CONTACTO_OFICINA",
    "group": "contacto",
    "label": "Oficina y horario",
    "labels": [
      "Dirección",
      "Horario",
      "URL de Google Maps (opcional)"
    ],
    "optional": true,
    "urls": [
      "contenido"
    ]
  },
  {
    "code": "CONTACTO_SOCIALES",
    "group": "contacto",
    "label": "Redes sociales",
    "labels": [
      "Facebook (URL HTTPS)",
      "Instagram (URL HTTPS)",
      "LinkedIn (URL HTTPS)"
    ],
    "optional": true,
    "urls": [
      "titulo",
      "subtitulo",
      "contenido"
    ]
  },
  {
    "code": "CONTACTO_SOCIALES_2",
    "group": "contacto",
    "label": "Otras redes",
    "labels": [
      "TikTok (URL HTTPS)",
      "YouTube (URL HTTPS)",
      "Otra red (URL HTTPS)"
    ],
    "optional": true,
    "urls": [
      "titulo",
      "subtitulo",
      "contenido"
    ]
  },
  {
    "code": "WEB_IDENTIDAD",
    "group": "configuracion",
    "label": "Identidad",
    "labels": [
      "Nombre comercial",
      "Rubro",
      "Razón social"
    ],
    "optional": false,
    "urls": []
  },
  {
    "code": "WEB_SEO",
    "group": "configuracion",
    "label": "SEO general",
    "labels": [
      "Título del sitio",
      "Descripción SEO",
      "Imagen para compartir (URL HTTPS)"
    ],
    "optional": true,
    "urls": [
      "contenido"
    ]
  },
  {
    "code": "WEB_PIE",
    "group": "configuracion",
    "label": "Pie de página",
    "labels": [
      "Encabezado (no se muestra)",
      "Texto legal",
      "Descripción"
    ],
    "optional": true,
    "urls": []
  },
  {
    "code": "WEB_IMAGENES",
    "group": "configuracion",
    "label": "Logo y favicon",
    "labels": [
      "Logo (URL HTTPS)",
      "Favicon (URL HTTPS)",
      "Logo alternativo claro (URL HTTPS)"
    ],
    "optional": true,
    "urls": [
      "titulo",
      "subtitulo",
      "contenido"
    ]
  },
  {
    "code": "WEB_FOTOS",
    "group": "configuracion",
    "label": "Fotografías institucionales",
    "labels": [
      "Portada Nosotros (URL HTTPS)",
      "Quiénes somos (URL HTTPS)",
      "Portada Contacto (URL HTTPS)"
    ],
    "optional": true,
    "urls": [
      "titulo",
      "subtitulo",
      "contenido"
    ]
  }
];

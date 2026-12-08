package monolithe.core_service.service.financiamiento;

final class MensajeElegibilidadPrepago {
    private MensajeElegibilidadPrepago() { }

    static String describir(String msg) {
        if (msg.contains("Inicial, reserva o historial")) return "La inicial, la reserva o los pagos deben estar acreditados y conciliados antes de simular.";
        if (msg.contains("tasa contractual") || msg.contains("Tasa contractual")) return "Las condiciones financieras originales del contrato aún deben verificarse.";
        if (msg.contains("cuotas exigibles") || msg.contains("cuotas adelantadas")) return "Hay cuotas pendientes de revisión, vencidas o adelantadas.";
        if (msg.contains("pagos pendientes")) return "Existen pagos pendientes de revisión o aplicación.";
        if (msg.contains("PREPAGO_NO_ELEGIBLE|")) return "Se necesita un financiamiento activo con contrato vigente y firma verificada.";
        return "Finanzas debe verificar el contrato, la inicial y el cronograma antes de simular.";
    }
}

import SwiftUI

struct CommandsGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(CommandCategory.catalog) { category in
                    Section {
                        ForEach(category.examples) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.phrase)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(item.usage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(Color.mayaCard)
                        }
                    } header: {
                        Label(category.title, systemImage: category.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Commandes & Usages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaAccent)
                }
            }
        }
    }
}

private struct CommandExample: Identifiable {
    let id = UUID()
    let phrase: String
    let usage: String
}

private struct CommandCategory: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    let examples: [CommandExample]

    static let catalog: [CommandCategory] = [
        CommandCategory(
            title: "Contrôle vocal & Fluidité",
            systemImage: "waveform",
            examples: [
                CommandExample(
                    phrase: "« Maya, … »",
                    usage: "Réveille Maya à tout moment (veille continue automatique dès l'ouverture)."
                ),
                CommandExample(
                    phrase: "« … point »",
                    usage: "Déclenche immédiatement la réponse (0,20 s) sans attendre la fin de silence."
                ),
                CommandExample(
                    phrase: "« Merci » ou « Merci Maya »",
                    usage: "Met la conversation en pause et replace Maya en veille silencieuse."
                ),
                CommandExample(
                    phrase: "« Stop » pendant que Maya parle",
                    usage: "Coupe immédiatement la parole à Maya sur iPhone, AirPods et lunettes (seule la commande « Stop » l'interrompt)."
                ),
                CommandExample(
                    phrase: "Zone de clavier permanente (bibliothèque)",
                    usage: "Écris directement à Maya en bas de l'écran d'accueil avec réponse silencieuse ou vocale."
                ),
                CommandExample(
                    phrase: "« Maya, désactive-toi »",
                    usage: "Coupe le micro, la veille et ferme complètement l'application."
                ),
                CommandExample(
                    phrase: "Tap sur la branche des lunettes",
                    usage: "Démarre ou coupe immédiatement une conversation mains libres."
                )
            ]
        ),
        CommandCategory(
            title: "Vision, Repas, OCR & Parking",
            systemImage: "camera",
            examples: [
                CommandExample(
                    phrase: "« Maya, analyse ce repas » / « Note ce repas »",
                    usage: "Prend la photo, estime calories et macros et l'enregistre dans Repas & Suivi (copie 1 clic vers Google Health)."
                ),
                CommandExample(
                    phrase: "« Lis ce menu » / « Lis cette notice / ce panneau »",
                    usage: "Mode Lecture OCR rapide : lit le texte et résume prix, allergènes ou consignes clés."
                ),
                CommandExample(
                    phrase: "« Retiens où j'ai garé ma voiture »",
                    usage: "Enregistre une photo et la position GPS exacte dans Repas & Suivi → Parking."
                ),
                CommandExample(
                    phrase: "« Où est ma voiture ? »",
                    usage: "Donne l'adresse enregistrée et ouvre l'itinéraire piéton dans Apple Plans."
                ),
                CommandExample(
                    phrase: "« Maya, traduis ce que j'entends » / bouton Traducteur",
                    usage: "Traducteur haute précision (écoute audio directe EN ↔ FR, espagnol, allemand, italien…)."
                ),
                CommandExample(
                    phrase: "« Prends une photo » / « Qu'est-ce qu'il y a devant moi ? »",
                    usage: "Capture et sauvegarde dans ta galerie Photos (avec ou sans analyse Gemini)."
                ),
                CommandExample(
                    phrase: "« Analyse la dernière photo de ma galerie »",
                    usage: "Lit et décrit la dernière image de ta photothèque iPhone."
                )
            ]
        ),
        CommandCategory(
            title: "Briefing, Réunions & Modes",
            systemImage: "sparkles",
            examples: [
                CommandExample(
                    phrase: "« Maya, mon briefing du matin »",
                    usage: "Résume météo locale, rendez-vous du jour, rappels, sommeil Fitbit et actualités."
                ),
                CommandExample(
                    phrase: "« Enregistre cette réunion » / « Enregistre ce cours »",
                    usage: "Transcrit en continu puis enregistre un résumé structuré avec actions dans Notes Maya."
                ),
                CommandExample(
                    phrase: "« Termine la réunion » / « Quitte le mode traducteur »",
                    usage: "Ferme le mode en cours (et génère aussitôt le résumé de la réunion)."
                ),
                CommandExample(
                    phrase: "« Passe en mode Très court / Argumenté / Coach / Étude / Discret »",
                    usage: "Adapte le style et la longueur des réponses (ou change de mode en 1 clic sur le badge coloré en haut)."
                )
            ]
        ),
        CommandCategory(
            title: "Mémoire, Voix connues & Notes",
            systemImage: "doc.text",
            examples: [
                CommandExample(
                    phrase: "« Retiens que je prends mon café sans sucre »",
                    usage: "Enregistre un souvenir durable consultable dans Notes → Mémoire."
                ),
                CommandExample(
                    phrase: "« Oublie que… » / « Supprime la conversation sur… »",
                    usage: "Supprime réellement un souvenir ou une discussion de l'historique Maya."
                ),
                CommandExample(
                    phrase: "« Retire un verre d'eau » / « Supprime ma séance de sport »",
                    usage: "Efface réellement les entrées correspondantes dans Repas & Suivi."
                ),
                CommandExample(
                    phrase: "« De quoi on a parlé la semaine dernière sur… ? »",
                    usage: "Recherche dans tout ton historique de conversations passées."
                ),
                CommandExample(
                    phrase: "« Qui est en train de parler ? »",
                    usage: "Identifie la personne qui parle parmi les voix enregistrées dans Réglages."
                ),
                CommandExample(
                    phrase: "« Note que je dois acheter du pain »",
                    usage: "Ajoute une note dans le carnet intégré Notes Maya."
                )
            ]
        ),
        CommandCategory(
            title: "Santé, Fitbit & Habitudes",
            systemImage: "heart",
            examples: [
                CommandExample(
                    phrase: "« J'ai bu un verre d'eau » / « J'ai fait ma séance de sport »",
                    usage: "Enregistre ton hydratation et tes habitudes dans Repas & Suivi → Habitudes."
                ),
                CommandExample(
                    phrase: "« Quel est mon bilan hydratation / repas du jour ? »",
                    usage: "Résume tes verres d'eau, tes repas photographiés et tes calories du jour."
                ),
                CommandExample(
                    phrase: "« Combien de pas aujourd'hui ? » / « Comment j'ai dormi ? »",
                    usage: "Lit tes pas, calories, sommeil et fréquence cardiaque depuis Google Fitbit."
                )
            ]
        ),
        CommandCategory(
            title: "Agenda, Rappels GPS & Réveils",
            systemImage: "calendar",
            examples: [
                CommandExample(
                    phrase: "« Rappelle-moi d'acheter du lait quand j'arrive à la maison »",
                    usage: "Crée un rappel géolocalisé à l'arrivée ou au départ d'un lieu favori ou d'une adresse."
                ),
                CommandExample(
                    phrase: "« Quels sont mes rendez-vous demain ? » / « Ajoute un RDV… »",
                    usage: "Consulte ou crée un événement dans ton Calendrier Apple."
                ),
                CommandExample(
                    phrase: "« Mets un minuteur de 10 minutes » / « Mets un réveil à 7 h 30 »",
                    usage: "Lance une alerte sonore et le raccourci Horloge « Maya Réveil »."
                )
            ]
        ),
        CommandCategory(
            title: "Messages, Musique, Plans & Hors-ligne",
            systemImage: "iphone",
            examples: [
                CommandExample(
                    phrase: "« Prépare un WhatsApp pour Sarah… » / « Prépare un mail pour… »",
                    usage: "Retrouve le contact et ouvre un brouillon WhatsApp ou Apple Mail pré-rempli."
                ),
                CommandExample(
                    phrase: "« Appelle Maman » / « Prépare un SMS… » / « Itinéraire vers… »",
                    usage: "Lance un appel, ouvre Messages ou un guidage Apple Plans."
                ),
                CommandExample(
                    phrase: "« Mets pause » / « Chanson suivante » / « Reprends la musique »",
                    usage: "Contrôle la lecture musicale et podcasts sur iPhone."
                ),
                CommandExample(
                    phrase: "Mode Hors-ligne automatique (avion / métro)",
                    usage: "Sans réseau, Maya répond quand même sur l'heure, la batterie, tes notes, ta mémoire, tes repas, ta voiture et les minuteurs."
                )
            ]
        )
    ]
}

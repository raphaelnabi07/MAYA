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
            title: "Contrôle vocal",
            systemImage: "waveform",
            examples: [
                CommandExample(
                    phrase: "« Maya, … »",
                    usage: "Réveille Maya à tout moment et pose ta question dans la même phrase."
                ),
                CommandExample(
                    phrase: "« … point »",
                    usage: "Termine ta phrase par « point » pour déclencher la réponse immédiatement."
                ),
                CommandExample(
                    phrase: "« Merci » ou « Merci Maya »",
                    usage: "Met la conversation en pause et replace Maya en veille silencieuse."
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
            title: "Photo & Vision",
            systemImage: "camera",
            examples: [
                CommandExample(
                    phrase: "« Maya, prends une photo »",
                    usage: "Prend une photo (iPhone ou Ray-Ban Meta) et l'enregistre dans ta galerie."
                ),
                CommandExample(
                    phrase: "« Qu'est-ce qu'il y a devant moi ? »",
                    usage: "Prend une photo, la sauvegarde dans ta galerie et l'analyse à voix haute."
                ),
                CommandExample(
                    phrase: "« Analyse la dernière photo de ma galerie »",
                    usage: "Lit la dernière image de ta photothèque pour la décrire ou la traduire."
                ),
                CommandExample(
                    phrase: "« Prends une photo et traduis ce texte »",
                    usage: "Capture, enregistre et lit la traduction en français."
                )
            ]
        ),
        CommandCategory(
            title: "Internet & Localisation",
            systemImage: "globe",
            examples: [
                CommandExample(
                    phrase: "« Quel temps fait-il ici ? »",
                    usage: "Combine ta position GPS et la recherche Google en temps réel."
                ),
                CommandExample(
                    phrase: "« Quelles sont les actualités aujourd'hui ? »",
                    usage: "Recherche en direct les infos, scores sportifs, horaires ou prix."
                ),
                CommandExample(
                    phrase: "« Où suis-je exactement ? »",
                    usage: "Donne ta rue, ta ville et ton code postal via le GPS de l'iPhone."
                )
            ]
        ),
        CommandCategory(
            title: "Mémoire, Voix & Notes",
            systemImage: "doc.text",
            examples: [
                CommandExample(
                    phrase: "« Retiens que je prends mon café sans sucre »",
                    usage: "Enregistre un souvenir durable consultable dans Notes → Mémoire."
                ),
                CommandExample(
                    phrase: "« Oublie que je prends mon café sans sucre »",
                    usage: "Supprime un souvenir devenu obsolète de la mémoire de Maya."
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
            title: "Agenda, Rappels & Réveils",
            systemImage: "calendar",
            examples: [
                CommandExample(
                    phrase: "« Quels sont mes rendez-vous demain ? »",
                    usage: "Consulte ton Calendrier Apple (et Google Agenda s'il est synchronisé dans iOS)."
                ),
                CommandExample(
                    phrase: "« Ajoute un RDV dentiste mardi à 14 h »",
                    usage: "Crée directement l'événement dans le Calendrier Apple."
                ),
                CommandExample(
                    phrase: "« Rappelle-moi d'appeler Paul ce soir »",
                    usage: "Ajoute la tâche dans l'app Apple Rappels."
                ),
                CommandExample(
                    phrase: "« Mets un minuteur de 10 minutes »",
                    usage: "Lance une alerte sonore à l'échéance demandée."
                ),
                CommandExample(
                    phrase: "« Mets un réveil à 7 h 30 »",
                    usage: "Programme l'alerte et déclenche le raccourci Horloge « Maya Réveil »."
                )
            ]
        ),
        CommandCategory(
            title: "Santé Google Fitbit",
            systemImage: "heart",
            examples: [
                CommandExample(
                    phrase: "« Combien de pas j'ai fait aujourd'hui ? »",
                    usage: "Lit tes pas, ta distance, tes calories et tes minutes actives Fitbit."
                ),
                CommandExample(
                    phrase: "« Comment j'ai dormi cette nuit ? »",
                    usage: "Résume ta durée totale de sommeil et tes phases (profond, léger, REM)."
                ),
                CommandExample(
                    phrase: "« Quelle est ma fréquence cardiaque ? »",
                    usage: "Donne ta fréquence cardiaque au repos synchronisée depuis Fitbit."
                )
            ]
        ),
        CommandCategory(
            title: "Contacts, Plans & iPhone",
            systemImage: "iphone",
            examples: [
                CommandExample(
                    phrase: "« Appelle Maman » / « Prépare un SMS pour… »",
                    usage: "Retrouve le numéro dans tes Contacts et ouvre l'appel ou Messages."
                ),
                CommandExample(
                    phrase: "« Itinéraire vers la Tour Eiffel »",
                    usage: "Ouvre directement le guidage dans Apple Plans."
                ),
                CommandExample(
                    phrase: "« Quel est le niveau de batterie ? »",
                    usage: "Indique la batterie restante de l'iPhone et la sortie audio active."
                )
            ]
        )
    ]
}

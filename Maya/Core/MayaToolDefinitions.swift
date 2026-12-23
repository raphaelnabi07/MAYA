import Foundation

struct AIToolCall: Sendable, Equatable {
    let name: String
    let arguments: [String: String]

    func stringArg(_ key: String) -> String {
        arguments[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func intArg(_ key: String) -> Int? {
        guard let raw = arguments[key]?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if let exact = Int(raw) { return exact }
        if let dbl = Double(raw) { return Int(round(dbl)) }
        return nil
    }

    func boolArg(_ key: String) -> Bool {
        let lower = arguments[key]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return lower == "true" || lower == "1" || lower == "yes" || lower == "oui"
    }
}

enum MayaToolDefinitions {
    static func declarations(includeWebSearch: Bool) -> [[String: Any]] {
        var tools: [[String: Any]] = []

        if includeWebSearch {
            tools.append([
                "name": "web_search",
                "description": "Effectue une recherche Google en temps réel sur Internet (météo actuelle, actualités, scores sportifs, horaires, prix, lieux ouverts, faits récents).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Requête précise à rechercher sur Google en français."
                        ]
                    ],
                    "required": ["query"]
                ]
            ])
        }

        tools.append(contentsOf: [
            [
                "name": "get_current_location",
                "description": "Obtient la position GPS et l'adresse actuelle de l'utilisateur (ville, rue, code postal, pays). À appeler avant une météo locale ou une recherche 'autour de moi'.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [:] as [String: Any]
                ]
            ],
            [
                "name": "get_calendar_events",
                "description": "Consulte les rendez-vous et événements du Calendrier Apple de l'utilisateur.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "days_ahead": [
                            "type": "INTEGER",
                            "description": "Nombre de jours à consulter à partir d'aujourd'hui (1 = aujourd'hui, 2 = aujourd'hui et demain, 7 = semaine)."
                        ]
                    ]
                ]
            ],
            [
                "name": "create_calendar_event",
                "description": "Crée un nouvel événement dans le Calendrier Apple de l'utilisateur.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING", "description": "Titre du rendez-vous."],
                        "start_iso": ["type": "STRING", "description": "Date et heure locale au format YYYY-MM-DDTHH:mm (ex. 2026-12-22T14:30)."],
                        "duration_minutes": ["type": "INTEGER", "description": "Durée en minutes (défaut 60)."],
                        "location": ["type": "STRING", "description": "Lieu optionnel."],
                        "notes": ["type": "STRING", "description": "Notes optionnelles."]
                    ],
                    "required": ["title", "start_iso"]
                ]
            ],
            [
                "name": "get_reminders",
                "description": "Lit les tâches et rappels Apple de l'utilisateur.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "include_completed": ["type": "BOOLEAN", "description": "Inclure les tâches terminées (défaut false)."]
                    ]
                ]
            ],
            [
                "name": "create_reminder",
                "description": "Ajoute un nouveau rappel ou une tâche dans l'application Rappels d'Apple.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING", "description": "Intitulé du rappel."],
                        "due_iso": ["type": "STRING", "description": "Date/heure d'échéance optionnelle au format YYYY-MM-DDTHH:mm."],
                        "notes": ["type": "STRING", "description": "Détails optionnels."]
                    ],
                    "required": ["title"]
                ]
            ],
            [
                "name": "create_note",
                "description": "Enregistre une nouvelle note personnelle dans le carnet de notes de Maya.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING", "description": "Titre court de la note."],
                        "body": ["type": "STRING", "description": "Contenu complet de la note."]
                    ],
                    "required": ["title", "body"]
                ]
            ],
            [
                "name": "search_notes",
                "description": "Recherche dans les notes enregistrées dans Maya, ou liste les dernières notes si query est vide.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": ["type": "STRING", "description": "Mot-clé à chercher (laisser vide pour lister les notes récentes)."]
                    ]
                ]
            ],
            [
                "name": "delete_note",
                "description": "Supprime une note de Maya correspondant au titre demandé.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title_query": ["type": "STRING", "description": "Titre ou mot-clé identifiant la note à supprimer."]
                    ],
                    "required": ["title_query"]
                ]
            ],
            [
                "name": "set_timer",
                "description": "Lance un minuteur iOS avec notification sonore au bout d'une durée donnée en secondes.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "seconds": ["type": "INTEGER", "description": "Durée en secondes (ex. 300 pour 5 minutes)."],
                        "label": ["type": "STRING", "description": "Nom du minuteur (ex. Pâtes, Pause)."]
                    ],
                    "required": ["seconds"]
                ]
            ],
            [
                "name": "set_alarm",
                "description": "Programme un réveil ou une alerte à une heure précise (notification locale + déclenchement du Raccourci Horloge iOS si configuré).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "hour": ["type": "INTEGER", "description": "Heure (0 à 23)."],
                        "minute": ["type": "INTEGER", "description": "Minute (0 à 59)."],
                        "label": ["type": "STRING", "description": "Libellé du réveil."],
                        "use_clock_shortcut": ["type": "BOOLEAN", "description": "Si true, lance aussi le Raccourci Apple Horloge configuré pour créer un vrai réveil iOS."]
                    ],
                    "required": ["hour", "minute"]
                ]
            ],
            [
                "name": "run_apple_shortcut",
                "description": "Exécute un Raccourci Apple iOS par son nom (domotique HomeKit, réveil Horloge, Spotify, Apple Notes, etc.).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "shortcut_name": ["type": "STRING", "description": "Nom exact du raccourci dans l'app Raccourcis."],
                        "input_text": ["type": "STRING", "description": "Texte optionnel passé en entrée au raccourci."]
                    ],
                    "required": ["shortcut_name"]
                ]
            ],
            [
                "name": "get_fitbit_health",
                "description": "Lit les données de santé Google Fitbit de l'utilisateur (pas, distance, calories, minutes actives, fréquence cardiaque au repos, sommeil profond/paradoxal/léger).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "date": ["type": "STRING", "description": "Date au format 'today', 'yesterday' ou 'YYYY-MM-DD' (défaut 'today')."]
                    ]
                ]
            ],
            [
                "name": "search_contacts",
                "description": "Recherche un contact dans le carnet d'adresses iPhone pour trouver son numéro ou son e-mail.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": ["type": "STRING", "description": "Prénom ou nom du contact."]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "trigger_phone_action",
                "description": "Lance une action iPhone : appeler un numéro ('call'), ouvrir un SMS ('sms'), ouvrir un brouillon WhatsApp ('whatsapp'), ouvrir un brouillon e-mail Apple Mail ('email'), ou ouvrir un itinéraire Apple Plans ('maps').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "action": ["type": "STRING", "description": "Type d'action : 'call', 'sms', 'whatsapp', 'email' ou 'maps'."],
                        "target": ["type": "STRING", "description": "Numéro de téléphone (call/sms/whatsapp), adresse e-mail (email) ou destination (maps)."],
                        "subject": ["type": "STRING", "description": "Objet optionnel pour un e-mail."],
                        "message_body": ["type": "STRING", "description": "Texte pré-rempli optionnel pour SMS, WhatsApp ou e-mail."]
                    ],
                    "required": ["action", "target"]
                ]
            ],
            [
                "name": "control_media",
                "description": "Contrôle la musique et les podcasts en cours sur l'iPhone : play, pause, next (suivante), previous (précédente), stop.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "action": ["type": "STRING", "description": "Action : 'play', 'pause', 'next', 'previous' ou 'stop'."]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "log_habit",
                "description": "Enregistre une habitude quotidienne : verre d'eau / hydratation, séance de sport, lecture, méditation, etc.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "habit_type": ["type": "STRING", "description": "Type d'habitude : 'eau', 'sport', 'marche', 'lecture', etc."],
                        "quantity": ["type": "NUMBER", "description": "Quantité (ex. 1 pour un verre d'eau ou une séance)."],
                        "unit": ["type": "STRING", "description": "Unité (ex. 'verre', 'séance', 'minutes')."],
                        "note": ["type": "STRING", "description": "Note optionnelle."]
                    ],
                    "required": ["habit_type"]
                ]
            ],
            [
                "name": "get_habits_summary",
                "description": "Donne le bilan d'hydratation (verres d'eau aujourd'hui) et des habitudes / séances de sport de la semaine.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "days": ["type": "INTEGER", "description": "Nombre de jours à résumer (défaut 7)."]
                    ]
                ]
            ],
            [
                "name": "get_meals_summary",
                "description": "Consulte les repas photographiés enregistrés aujourd'hui (ou sur les derniers jours) avec total calories, protéines, glucides et lipides.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "days": ["type": "INTEGER", "description": "Nombre de jours (1 = aujourd'hui, 7 = semaine)."]
                    ]
                ]
            ],
            [
                "name": "create_location_reminder",
                "description": "Crée un rappel géolocalisé qui sonne en arrivant ou en quittant un lieu (ex. Maison, Travail, Salle, ou une adresse).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING", "description": "Intitulé du rappel."],
                        "place_name": ["type": "STRING", "description": "Nom du lieu favori (Maison, Travail…) ou adresse complète."],
                        "on_exit": ["type": "BOOLEAN", "description": "Si true, déclenche au départ ; si false (défaut), déclenche à l'arrivée."]
                    ],
                    "required": ["title", "place_name"]
                ]
            ],
            [
                "name": "find_saved_spot",
                "description": "Retrouve la dernière place de parking / voiture enregistrée et ouvre l'itinéraire piéton si demandé.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "open_maps": ["type": "BOOLEAN", "description": "Si true, ouvre l'itinéraire piéton dans Apple Plans."]
                    ]
                ]
            ],
            [
                "name": "get_device_status",
                "description": "Donne le niveau de batterie de l'iPhone, son état de charge, la date/heure exacte et le périphérique audio connecté.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [:] as [String: Any]
                ]
            ],
            [
                "name": "save_memory",
                "description": "Mémorise durablement un fait personnel, une préférence, une habitude, un projet ou une information sur une personne pour que Maya s'en souvienne dans toutes les futures conversations.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "fact": [
                            "type": "STRING",
                            "description": "Fait concis à retenir (ex. « Préfère le café sans sucre », « Habite à Lyon »)."
                        ],
                        "category": [
                            "type": "STRING",
                            "description": "Catégorie optionnelle : préférence, personne, projet, habitude, santé ou général."
                        ],
                        "speaker_name": [
                            "type": "STRING",
                            "description": "Prénom de la personne concernée (laisser vide si c'est le propriétaire ou général)."
                        ]
                    ],
                    "required": ["fact"]
                ]
            ],
            [
                "name": "recall_memories",
                "description": "Consulte la mémoire longue durée de Maya pour retrouver des faits, préférences ou informations sur une personne.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Mot-clé optionnel pour filtrer les souvenirs (laisser vide pour tout lire)."
                        ],
                        "speaker_name": [
                            "type": "STRING",
                            "description": "Prénom optionnel pour filtrer les souvenirs liés à une personne précise."
                        ]
                    ]
                ]
            ],
            [
                "name": "forget_memory",
                "description": "Supprime réellement un ou plusieurs souvenirs de la mémoire longue durée de Maya lorsque l'utilisateur demande d'oublier ou supprimer une information mémorisée. Passe 'all' dans query pour tout effacer.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Mot-clé identifiant le souvenir à oublier, ou 'all' pour vider toute la mémoire."
                        ]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "search_conversation_history",
                "description": "Recherche dans tout l'historique des conversations passées avec Maya (pour retrouver une réponse, une date, une idée ou un échange antérieur).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Mot-clé ou sujet à rechercher dans les conversations passées."
                        ]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "delete_conversation",
                "description": "Supprime RÉELLEMENT une ou plusieurs conversations de l'historique enregistré dans l'application Maya. Appelle toujours cet outil quand l'utilisateur demande de supprimer une conversation ou son historique.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Mot-clé dans le titre ou les messages de la conversation à supprimer (laisser vide si scope = 'last' ou 'all')."
                        ],
                        "scope": [
                            "type": "STRING",
                            "description": "'matching' (défaut, supprime les conversations contenant query), 'last' (supprime la dernière conversation passée), ou 'all' (efface tout l'historique)."
                        ]
                    ]
                ]
            ],
            [
                "name": "delete_habit",
                "description": "Supprime RÉELLEMENT des verres d'eau, séances de sport ou habitudes enregistrées dans le suivi Maya. Appelle toujours cet outil quand l'utilisateur demande de supprimer ou retirer un verre d'eau, une séance de sport ou une habitude.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "habit_type": [
                            "type": "STRING",
                            "description": "Type à supprimer : 'eau', 'sport', ou 'all' (toutes habitudes)."
                        ],
                        "scope": [
                            "type": "STRING",
                            "description": "'last' (défaut, supprime la ou les dernières entrées), 'today' (tout aujourd'hui pour ce type), ou 'all' (tout l'historique pour ce type)."
                        ],
                        "count": [
                            "type": "INTEGER",
                            "description": "Quantité optionnelle à retirer (ex. 1 pour retirer 1 verre d'eau ou 1 séance)."
                        ]
                    ],
                    "required": ["habit_type"]
                ]
            ],
            [
                "name": "delete_meal",
                "description": "Supprime RÉELLEMENT un ou plusieurs repas enregistrés dans la section Repas & Suivi.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": [
                            "type": "STRING",
                            "description": "Nom ou mot-clé du repas à supprimer (optionnel si scope = 'last', 'today' ou 'all')."
                        ],
                        "scope": [
                            "type": "STRING",
                            "description": "'matching' (par nom), 'last' (dernier repas), 'today' (repas d'aujourd'hui), ou 'all' (tous les repas)."
                        ]
                    ]
                ]
            ]
        ])

        return tools
    }

    static func userFacingActivityLabel(for toolName: String) -> String {
        switch toolName {
        case "web_search": return "Recherche sur Google…"
        case "get_current_location": return "Localisation GPS…"
        case "get_calendar_events": return "Consultation du calendrier…"
        case "create_calendar_event": return "Création de l'événement…"
        case "get_reminders": return "Lecture des rappels…"
        case "create_reminder": return "Ajout du rappel…"
        case "create_note": return "Enregistrement de la note…"
        case "search_notes": return "Recherche dans les notes…"
        case "delete_note": return "Suppression de la note…"
        case "set_timer": return "Réglage du minuteur…"
        case "set_alarm": return "Réglage du réveil…"
        case "run_apple_shortcut": return "Lancement du raccourci iOS…"
        case "get_fitbit_health": return "Lecture des données Fitbit…"
        case "search_contacts": return "Recherche dans les contacts…"
        case "trigger_phone_action": return "Ouverture sur l'iPhone…"
        case "get_device_status": return "Vérification de l'iPhone…"
        case "save_memory": return "Mémorisation…"
        case "recall_memories": return "Lecture de la mémoire…"
        case "forget_memory": return "Mise à jour de la mémoire…"
        case "search_conversation_history": return "Recherche dans l'historique…"
        case "delete_conversation": return "Suppression dans l'historique…"
        case "delete_habit": return "Suppression dans le suivi…"
        case "delete_meal": return "Suppression du repas…"
        case "control_media": return "Contrôle de la musique…"
        case "log_habit": return "Enregistrement de l'habitude…"
        case "get_habits_summary": return "Bilan hydratation et habitudes…"
        case "get_meals_summary": return "Lecture des repas enregistrés…"
        case "create_location_reminder": return "Création du rappel géolocalisé…"
        case "find_saved_spot": return "Recherche de la place enregistrée…"
        default: return "Action en cours…"
        }
    }
}

with open('lib/screens/edit_screen.dart', 'r', encoding='utf-8') as f:
    content = f.read()

marker_pos = content.rfind("/// Parameter für Hintergrund-Speichern")
print(f"Marker position: {marker_pos}")

class_end_pos = content.rfind("}\n\n/// Parameter für Hintergrund-Speichern")
print(f"Class end position: {class_end_pos}")

if class_end_pos > 0:
    new_content = content[:class_end_pos + 1] + "\n\n" + content[marker_pos:]
    with open('lib/screens/edit_screen.dart', 'w', encoding='utf-8') as f:
        f.write(new_content)
    print("Fixed duplicate methods")
else:
    print("Could not find class end")

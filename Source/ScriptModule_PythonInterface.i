/**
    bespoke synth, a software modular synthesizer
    Copyright (C) 2021 Ryan Challinor (contact: awwbees@gmail.com)

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.
**/
/*
  ==============================================================================

    ScriptModule_PythonInterface.i
    Created: 21 May 2020 11:14:51pm
    Author:  Ryan Challinor

  ==============================================================================
*/

#include "ScriptModule.h"
#include "ModularSynth.h"
#include "IDrawableModule.h"
#include "NoteStepSequencer.h"
#include "StepSequencer.h"
#include "NoteCanvas.h"
#include "SamplePlayer.h"
#include "GridModule.h"
#include "MidiController.h"
#include "LinnstrumentControl.h"
#include "OscController.h"
#include "OSCOutput.h"
#include "EnvelopeModulator.h"
#include "DrumPlayer.h"
#include "VSTPlugin.h"
#include "Snapshots.h"
#include "BassLineSequencer.h"
#include "CircleSequencer.h"
#include "DotSequencer.h"
#include "EffectChain.h"
#include "EffectFactory.h"
#include "IAudioEffect.h"
#include "ControlInterface.h"
#include "Beats.h"
#include "AbletonDeviceShared.h"
#include "Amplifier.h"
#include "SessionOrganizer.h"
#include "TrackOrganizer.h"
#include "Slider.h"
#include "Checkbox.h"
#include "DropdownList.h"
#include "RadioButton.h"
#include "ClickButton.h"
#include "TextEntry.h"
#include "UIGrid.h"
#include "IAudioSource.h"

#include "leathers/push"
#include "leathers/unused-value"
#include "leathers/range-loop-analysis"
   #include "pybind11/embed.h"
   #include "pybind11/stl.h"
#include "leathers/pop"

namespace py = pybind11;
using namespace pybind11::literals;

namespace
{
   std::string GetControlType(IUIControl* control)
   {
      if (dynamic_cast<FloatSlider*>(control))
         return "float_slider";
      if (dynamic_cast<IntSlider*>(control))
         return "int_slider";
      if (dynamic_cast<Checkbox*>(control))
         return "checkbox";
      if (dynamic_cast<DropdownList*>(control))
         return "dropdown";
      if (dynamic_cast<RadioButton*>(control))
         return "radio";
      if (dynamic_cast<ClickButton*>(control))
         return "button";
      if (dynamic_cast<TextEntry*>(control))
         return "text_entry";
      if (dynamic_cast<UIGrid*>(control))
         return "grid";
      return "other";
   }

   //the labeled choices of a dropdown or radio button, as (label, value). empty for other controls
   std::vector<std::pair<std::string, int>> GetControlOptions(IUIControl* control)
   {
      std::vector<std::pair<std::string, int>> options;
      if (auto* dropdown = dynamic_cast<DropdownList*>(control))
      {
         for (int i = 0; i < dropdown->GetNumValues(); ++i)
            options.emplace_back(dropdown->GetElement(i).mLabel, dropdown->GetElement(i).mValue);
      }
      else if (auto* radio = dynamic_cast<RadioButton*>(control))
      {
         for (int i = 0; i < radio->GetNumValues(); ++i)
            options.emplace_back(radio->GetElement(i).mLabel, radio->GetElement(i).mValue);
      }
      return options;
   }

   py::dict GetControlInfo(IUIControl* control)
   {
      py::dict info;
      info["path"] = control->Path();
      info["name"] = std::string(control->Name());
      info["type"] = GetControlType(control);
      info["value"] = control->GetValue();
      info["display_value"] = control->GetDisplayValue(control->GetValue());
      float min, max;
      control->GetRange(min, max);
      info["min"] = min;
      info["max"] = max;
      info["visible"] = control->IsShowing();
      if (auto* textEntry = dynamic_cast<TextEntry*>(control))
         info["text"] = std::string(textEntry->GetText());
      if (auto* grid = dynamic_cast<UIGrid*>(control))
      {
         info["cols"] = grid->GetCols();
         info["rows"] = grid->GetRows();
      }
      auto options = GetControlOptions(control);
      if (!options.empty() || dynamic_cast<DropdownList*>(control) != nullptr || dynamic_cast<RadioButton*>(control) != nullptr)
      {
         py::list optionList;
         if (!options.empty()) //their own range is often just 0-1, report the span of their choices' values instead
         {
            info["min"] = std::min_element(options.begin(), options.end(), [](const auto& a, const auto& b) { return a.second < b.second; })->second;
            info["max"] = std::max_element(options.begin(), options.end(), [](const auto& a, const auto& b) { return a.second < b.second; })->second;
         }
         for (const auto& option : options)
         {
            py::dict entry;
            entry["label"] = option.first;
            entry["value"] = option.second;
            optionList.append(entry);
         }
         info["options"] = optionList;
      }
      //several options can be on at once: the value is a bitmask (bit n = option value n), and set(n) toggles bit n
      if (auto* radio = dynamic_cast<RadioButton*>(control); radio != nullptr && radio->IsBitmask())
         info["multiselect"] = true;
      return info;
   }

   //the value of the dropdown or radio button choice with this label
   float GetValueForLabel(IUIControl* control, const std::string& label)
   {
      auto options = GetControlOptions(control);
      for (const auto& option : options)
      {
         if (option.first == label)
            return option.second;
      }
      std::string available;
      for (const auto& option : options)
         available += (available.empty() ? "" : ", ") + ("\"" + option.first + "\"");
      throw py::value_error("\"" + label + "\" is not an option of " + control->Path() + ". options: " + (available.empty() ? "(none)" : available));
   }

   //the text a control shows: a text entry's text, or the label of a dropdown or radio button's current choice
   std::string GetControlText(IUIControl* control)
   {
      if (auto* textEntry = dynamic_cast<TextEntry*>(control))
         return textEntry->GetText();
      if (dynamic_cast<DropdownList*>(control) != nullptr || dynamic_cast<RadioButton*>(control) != nullptr)
      {
         for (const auto& option : GetControlOptions(control))
         {
            if (option.second == (int)control->GetValue())
               return option.first;
         }
         return "";
      }
      throw py::type_error(control->Path() + " is a " + GetControlType(control) + ", text only works on text entries, dropdowns and radio buttons");
   }

   //looks up a control by its path relative to the module, which may go into child modules ("freeverb~roomsize" on an effectchain)
   IUIControl* FindModuleControl(IDrawableModule& module, const std::string& path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      IUIControl* control = module.FindUIControl(path.c_str(), false);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      if (control == nullptr && path.find('~') != std::string::npos)
      {
         //walk down through the child modules named in the path
         std::vector<std::string> tokens = ofSplitString(path, "~");
         IDrawableModule* owner = &module;
         for (size_t i = 0; i + 1 < tokens.size() && owner != nullptr; ++i)
            owner = owner->FindChild(tokens[i], false);
         if (owner != nullptr)
            control = owner->FindUIControl(tokens.back().c_str(), false);
      }
      if (control == nullptr)
         throw py::key_error("no control \"" + path + "\" on module \"" + module.Path() + "\"");
      return control;
   }

   IUIControl* FindScriptControl(ScriptModule& module, const std::string& path)
   {
      IUIControl* control = module.GetUIControl(path);
      if (control == nullptr)
         throw py::key_error("no control \"" + path + "\"");
      return control;
   }

   IUIControl* FindControlByFullPath(const std::string& path)
   {
      IUIControl* control = TheSynth->FindUIControl(path);
      if (control == nullptr)
         throw py::key_error("no control \"" + path + "\"");
      return control;
   }

   std::vector<std::string> GetControlPaths(IDrawableModule* module, bool includeHidden, bool relative)
   {
      std::vector<std::string> paths;
      if (module == nullptr)
         return paths;
      std::string prefix = module->Path() + "~";
      std::vector<IUIControl*> controls = module->GetUIControls();
      for (auto* grid : module->GetUIGrids())
         controls.push_back(grid);
      for (auto* control : controls)
      {
         if (control == nullptr || (!includeHidden && !control->IsShowing()))
            continue;
         std::string path = control->Path();
         if (relative && path.rfind(prefix, 0) == 0)
            path = path.substr(prefix.length());
         paths.push_back(path);
      }
      return paths;
   }

   //a savestate path: relative paths are relative to the data folder, like the command line's
   std::string ResolveSaveStatePath(std::string path)
   {
      if (!juce::File::isAbsolutePath(path))
         path = ofToDataPath(path);
      return path;
   }

   //same names as the module documentation (HelpDisplay)
   std::string GetCategoryName(ModuleCategory category)
   {
      switch (category)
      {
         case kModuleCategory_Note: return "note effects";
         case kModuleCategory_Synth: return "synths";
         case kModuleCategory_Audio: return "audio effects";
         case kModuleCategory_Instrument: return "instruments";
         case kModuleCategory_Processor: return "effect chain";
         case kModuleCategory_Modulator: return "modulators";
         case kModuleCategory_Pulse: return "pulse";
         case kModuleCategory_Other: return "other";
         case kModuleCategory_Unknown: return "unknown";
      }
      return "unknown";
   }

   UIGrid* FindGrid(IDrawableModule& module, const std::string& path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      IUIControl* control = module.FindUIControl(path.c_str(), false);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      auto* grid = dynamic_cast<UIGrid*>(control);
      if (grid == nullptr)
         throw py::value_error("'" + path + "' is not a grid of '" + module.Path() + "'");
      return grid;
   }

   void CheckGridValue(float value)
   {
      if (!(value >= 0 && value <= 1))
         throw py::value_error("a grid cell goes from 0 to 1");
   }

   py::dict GetGridCells(UIGrid* grid)
   {
      py::list cells;
      for (int row = 0; row < grid->GetRows(); ++row)
      {
         py::list values;
         for (int col = 0; col < grid->GetCols(); ++col)
            values.append(grid->GetVal(col, row));
         cells.append(values);
      }
      return py::dict("cols"_a = grid->GetCols(), "rows"_a = grid->GetRows(), "cells"_a = cells);
   }

   std::string GetConnectionTypeName(ConnectionType type)
   {
      switch (type)
      {
         case kConnectionType_Note: return "note";
         case kConnectionType_Audio: return "audio";
         case kConnectionType_UIControl: return "uicontrol";
         case kConnectionType_Grid: return "grid";
         case kConnectionType_Special: return "special";
         case kConnectionType_Pulse: return "pulse";
         case kConnectionType_Modulator: return "modulator";
         case kConnectionType_ValueSetter: return "valuesetter";
      }
      return "unknown";
   }

   PatchCableSource* GetOutput(IDrawableModule& module, int output)
   {
      PatchCableSource* source = (output >= 0) ? module.GetPatchCableSource(output) : nullptr;
      if (source == nullptr)
         throw py::index_error("'" + module.Path() + "' has no output " + ofToString(output));
      return source;
   }

   IClickable* FindCableTarget(const std::string& path)
   {
      IClickable* target = TheSynth->FindModule(path);
      if (target == nullptr)
         target = TheSynth->FindUIControl(path);
      if (target == nullptr)
         throw py::value_error("no module or control '" + path + "'");
      return target;
   }

   py::dict GetParameterInfo(int index, juce::AudioProcessorParameter* parameter)
   {
      py::dict info("index"_a = index,
                    "name"_a = parameter->getName(64).toStdString(),
                    "value"_a = parameter->getValue(),
                    "display"_a = parameter->getCurrentValueAsText().toStdString());
      if (auto* withID = dynamic_cast<juce::HostedAudioProcessorParameter*>(parameter))
         info["id"] = withID->getParameterID().toStdString();
      if (parameter->getLabel().isNotEmpty())
         info["unit"] = parameter->getLabel().toStdString();
      if (parameter->isBoolean())
         info["boolean"] = true;
      if (parameter->isDiscrete())
      {
         info["steps"] = parameter->getNumSteps();
         py::list options;
         for (const auto& option : parameter->getAllValueStrings())
            options.append(option.toStdString());
         //JUCE's VST3 host never lists value strings, so ask the plugin for the text of each step
         //(only for a few steps: some plugins report hundreds for parameters that are nearly continuous)
         const int steps = parameter->getNumSteps();
         if (options.empty() && steps >= 2 && steps <= 64)
         {
            for (int i = 0; i < steps; ++i)
               options.append(parameter->getText((float)i / (float)(steps - 1), 64).toStdString());
         }
         if (!options.empty())
            info["options"] = options;
      }
      return info;
   }

   juce::AudioProcessorParameter* GetParameter(VSTPlugin& vstplugin, int index)
   {
      auto* processor = vstplugin.GetAudioProcessor();
      if (processor == nullptr || !vstplugin.IsPluginReady())
         throw std::runtime_error("no plugin is loaded in '" + vstplugin.Path() + "'");
      const auto& parameters = processor->getParameters();
      if (index < 0 || index >= parameters.size())
         throw py::index_error("'" + vstplugin.Path() + "' has no parameter " + ofToString(index));
      return parameters[index];
   }

   py::dict GetPluginInfo(const juce::PluginDescription& desc)
   {
      return py::dict("name"_a = desc.name.toStdString(),
                      "manufacturer"_a = desc.manufacturerName.toStdString(),
                      "format"_a = desc.pluginFormatName.toStdString(),
                      "category"_a = desc.category.toStdString(),
                      "identifier"_a = desc.createIdentifierString().toStdString(),
                      "instrument"_a = desc.isInstrument);
   }

   //by identifier (any scanned format), then by name among the plugins the spawn menu offers: exact, then partial
   juce::PluginDescription FindPlugin(const std::string& query)
   {
      std::vector<juce::PluginDescription> available;
      VSTLookup::GetAvailableVSTs(available); //also loads the scanned list the first time

      juce::String wanted(query);
      for (const auto& desc : TheSynth->GetKnownPluginList().getTypes())
      {
         if (desc.createIdentifierString() == wanted)
            return desc;
      }

      std::vector<juce::PluginDescription> matches;
      for (const auto& desc : available)
      {
         if (desc.name.equalsIgnoreCase(wanted))
            matches.push_back(desc);
      }
      if (matches.empty())
      {
         for (const auto& desc : available)
         {
            if (desc.name.containsIgnoreCase(wanted))
               matches.push_back(desc);
         }
      }

      if (matches.size() == 1)
         return matches[0];
      if (matches.empty())
         throw py::value_error("no plugin matches '" + query + "', see bespoke.get_plugins()");

      std::string candidates;
      for (const auto& desc : matches)
         candidates += "\n" + desc.name.toStdString() + " (" + desc.pluginFormatName.toStdString() + "): " + desc.createIdentifierString().toStdString();
      throw py::value_error("'" + query + "' matches several plugins, pass one of these identifiers:" + candidates);
   }

   //same labels as the spawn menu's categories (HelpDisplay.cpp)
   std::string CategoryLabel(ModuleCategory category)
   {
      switch (category)
      {
         case kModuleCategory_Note: return "note effects";
         case kModuleCategory_Synth: return "synths";
         case kModuleCategory_Audio: return "audio effects";
         case kModuleCategory_Instrument: return "instruments";
         case kModuleCategory_Processor: return "effect chain";
         case kModuleCategory_Modulator: return "modulators";
         case kModuleCategory_Pulse: return "pulse";
         case kModuleCategory_Other: return "other";
         default: return "unknown";
      }
   }
}

PYBIND11_EMBEDDED_MODULE(bespoke, m) {
   // `m` is a `py::module` which is used to bind functions and classes
   m.def("get_measure_time", []()
   {
      return ScriptModule::GetScriptMeasureTime();
   });
   m.def("get_measure", []()
   {
      return (int)ScriptModule::GetScriptMeasureTime();
   });
   m.def("reset_transport", []()
   {
      TheTransport->Reset();
   });
   m.def("get_step", [](int subdivision)
   {
      float subdivide = subdivision * ScriptModule::GetTimeSigRatio();
      return int(ScriptModule::GetScriptMeasureTime() * subdivide);
   });
   m.def("count_per_measure", [](int subdivision)
   {
      float subdivide = subdivision * ScriptModule::GetTimeSigRatio();
      return int(subdivide);
   });
   m.def("time_until_subdivision", [](int subdivision)
   {
      float subdivide = subdivision * ScriptModule::GetTimeSigRatio();
      float measureTime = ScriptModule::GetScriptMeasureTime();
      return ceil(measureTime * subdivide + .0001f) / subdivide - measureTime;
   });
   ///example: me.schedule_call(bespoke.time_until_subdivision(1), "on_downbeat()")
   m.def("get_time_sig_ratio", []()
   {
      return ScriptModule::GetTimeSigRatio();
   });
   m.def("get_root", []()
   {
      return TheScale->ScaleRoot();
   });
   m.def("get_scale", []()
   {
      auto scalePitches = TheScale->GetScalePitches().GetPitches();
      if (scalePitches.size() == 0)
      {
         for (int i=0; i<TheScale->GetPitchesPerOctave(); ++i)
            scalePitches.push_back(i);
      }
      return scalePitches;
   });
   m.def("get_scale_range", [](int octave, int count)
   {
      int root = TheScale->ScaleRoot();
      auto scalePitches = TheScale->GetScalePitches().GetPitches();
      if (scalePitches.size() == 0)
      {
         for (int i=0; i<TheScale->GetPitchesPerOctave(); ++i)
            scalePitches.push_back(i);
      }
      size_t numPitches = scalePitches.size();
      std::vector<int> ret(count);
      for (int i=0; i<count; ++i)
         ret[i] = scalePitches[i % numPitches] + TheScale->GetPitchesPerOctave() * (octave + i / numPitches) + root;
      return ret;
   });
   m.def("tone_to_pitch", [](int index)
   {
      return TheScale->GetPitchFromTone(index);
   });
   m.def("name_to_pitch", [](std::string noteName)
   {
      return PitchFromNoteName(noteName);
   });
   m.def("pitch_to_name", [](int pitch)
   {
      return NoteName(pitch);
   });
   m.def("pitch_to_freq", [](float pitch)
   {
      return TheScale->PitchToFreq(pitch);
   });
   m.def("get_tempo", []()
   {
      return TheTransport->GetTempo();
   });
   m.def("set_background_text", [](std::string str, float size, float xPos, float yPos, float red, float green, float blue)
   {
      ScriptModule::sBackgroundTextString = str;
      ScriptModule::sBackgroundTextSize = size;
      ScriptModule::sBackgroundTextPos.set(xPos, yPos);
      ScriptModule::sBackgroundTextColor.set(red * 255, green * 255, blue * 255);
   }, "str"_a, "size"_a=50, "xPos"_a = 150, "yPos"_a = 250, "red"_a = 1, "green"_a = 1, "blue"_a = 1);
   ///example: bespoke.set_background_text('"' + '"\n"'.join(bespoke.get_controls("transport")) + '"', 14, 0, 50, 1, 1, 1)
   m.def("random", [](int seed, int index)
   {
      return DeterministicRandom(seed, index);
   });
   m.def("get_modules", []()
   {
      std::vector<IDrawableModule*> modules;
      TheSynth->GetAllModules(modules);
      std::vector<std::string> paths;
      for (auto* module : modules)
      {
         if (module)
            paths.push_back(module->Path());
      }
      return paths;
   });
   m.def("get_controls", [](std::string path, bool include_hidden)
   {
      return GetControlPaths(TheSynth->FindModule(std::move(path)), include_hidden, !K(relative));
   }, "path"_a, "include_hidden"_a = false);
   ///returns the full paths of a module's controls. hidden controls are left out unless include_hidden is True
   ///example: bespoke.get_controls("oscillator")
   m.def("get_plugins", []()
   {
      std::vector<juce::PluginDescription> vsts;
      VSTLookup::GetAvailableVSTs(vsts);
      py::list ret;
      for (const auto& desc : vsts)
         ret.append(GetPluginInfo(desc));
      return ret;
   });
   ///scanned plugins, as offered by the spawn menu: list of {name, manufacturer, format, category, identifier, instrument}
   m.def("get_prefabs", []()
   {
      std::vector<ModuleFactory::Spawnable> prefabs;
      ModuleFactory::GetPrefabs(prefabs);
      std::vector<std::string> ret;
      for (const auto& prefab : prefabs)
         ret.push_back(prefab.mLabel);
      return ret;
   });
   ///prefab files (.pfb) in the prefabs folder, as offered by the spawn menu
   m.def("get_module_types", []()
   {
      py::list ret;
      for (auto category : { kModuleCategory_Note, kModuleCategory_Synth, kModuleCategory_Audio, kModuleCategory_Instrument,
                             kModuleCategory_Processor, kModuleCategory_Modulator, kModuleCategory_Pulse, kModuleCategory_Other })
      {
         for (const auto& spawnable : TheSynth->GetModuleFactory()->GetSpawnableModules(category))
         {
            if (spawnable.mSpawnMethod != ModuleFactory::SpawnMethod::Module)
               continue; //the audio category also lists the effects an effect chain holds
            ModuleFactory::ModuleInfo info = TheSynth->GetModuleFactory()->GetModuleInfo(spawnable.mLabel);
            ret.append(py::dict("type"_a = spawnable.mLabel,
                                "category"_a = CategoryLabel(category),
                                "experimental"_a = info.mIsExperimental,
                                "accepts_audio"_a = info.mCanReceiveAudio,
                                "accepts_notes"_a = info.mCanReceiveNotes,
                                "accepts_pulses"_a = info.mCanReceivePulses));
         }
      }
      return ret;
   });
   ///module types the spawn menu offers: list of {type, category, experimental, accepts_audio, accepts_notes, accepts_pulses}. effect chain effects are in effectchain.get_effect_types()
   m.def("get_tooltips_file", []()
   {
      return ofToResourcePath(UserPrefs.tooltips.Get());
   });
   ///path of the tooltips file Bespoke uses, as chosen in the settings: "module~description" lines, each followed by its "~control~description" lines
   m.def("get_control_info", [](std::string path)
   {
      return GetControlInfo(FindControlByFullPath(path));
   });
   ///returns a dict describing a control: path, name, type, value, display_value, min, max, visible, plus "options" (list of {label, value}) for dropdowns and radio buttons and "text" for text entries. raises KeyError if there's no such control
   ///example: bespoke.get_control_info("oscillator~osc")
   m.def("load_state", [](std::string path)
   {
      path = ResolveSaveStatePath(path);
      if (!juce::File(path).existsAsFile())
         throw py::value_error("no savestate file at \"" + path + "\"");
      TheSynth->OpenSaveStateFile(path);
   });
   ///loads a savestate (.bsk). this happens after the current script call finishes, and replaces every module, including the script that called it. relative paths are relative to the data folder
   ///example: bespoke.load_state("savestate/mysong.bsk")
   m.def("save_state", [](std::string path)
   {
      path = ResolveSaveStatePath(path);
      if (juce::File(path).getFileExtension().isEmpty())
         path += ".bsk";
      TheSynth->SaveStateToFile(path);
      return path;
   });
   ///saves the current state to a .bsk file and returns the path it saves to. the file is written once the next frame is drawn (to capture its screenshot), not immediately. relative paths are relative to the data folder
   ///example: bespoke.save_state("savestate/mysong.bsk")
   m.def("get_savestate_path", []()
   {
      return TheSynth->GetLastSavePath();
   });
   ///returns the path of the savestate that was last loaded or saved, or an empty string if there isn't one
   m.def("location_recall", [](char location)
   {
      TheSynth->GetLocationZoomer()->MoveToLocation(location);
   });
   ///move to saved location (0-255). "1" - "9" match the minimap and function key shortcuts: SHIFT+"1" - "9"
   ///example: bespoke.location_recall("1")
   ///example: bespoke.location_recall(49)
   m.def("location_store", [](char location)
   {
      TheSynth->GetLocationZoomer()->WriteCurrentLocation(location);
   });
}

PYBIND11_EMBEDDED_MODULE(scriptmodule, m)
{
   m.def("get_me", [](int scriptModuleIndex)
   {
      return ScriptModule::sScriptModules[scriptModuleIndex];
   }, py::return_value_policy::reference);
   py::class_<ScriptModule, IDrawableModule>(m, "scriptmodule")
      .def("play_note", [](ScriptModule& module, float pitch, float velocity, float length, float pan, int output_index)
      {
         module.PlayNoteFromScript(pitch, velocity, pan, output_index);
         module.PlayNoteFromScriptAfterDelay(pitch, 0, length, 0, output_index);
      }, "pitch"_a, "velocity"_a, "length"_a=1.0/16.0, "pan"_a = 0, "output_index"_a = 0)
      ///example: me.play_note(60, 127, 1.0/8)
      .def("schedule_note", [](ScriptModule& module, float delay, float pitch, float velocity, float length, float pan, int output_index)
      {
         module.PlayNoteFromScriptAfterDelay(pitch, velocity, delay, pan, output_index);
         module.PlayNoteFromScriptAfterDelay(pitch, 0, delay + length, 0, output_index);
      }, "delay"_a, "pitch"_a, "velocity"_a, "length"_a=1.0/16.0, "pan"_a = 0, "output_index"_a = 0)
      ///example: me.schedule_note(1.0/4, 60, 127, 1.0/8)
      .def("schedule_note_msg", [](ScriptModule& module, float delay, float pitch, float velocity, float pan, int output_index)
      {
         module.PlayNoteFromScriptAfterDelay(pitch, velocity, delay, pan, output_index);
      }, "delay"_a, "pitch"_a, "velocity"_a, "pan"_a = 0, "output_index"_a = 0)
      .def("schedule_call", [](ScriptModule& module, float delay, std::string method)
      {
         module.ScheduleMethod(method, delay);
      })
      ///example: me.schedule_call(1.0/4, "dotask()")
      .def("note_msg", [](ScriptModule& module, float pitch, float velocity, float pan, int output_index)
      {
         module.PlayNoteFromScript(pitch, velocity, pan, output_index);
      }, "pitch"_a, "velocity"_a, "pan"_a = 0, "output_index"_a = 0)
      .def("get", [](ScriptModule& module, std::string path)
      {
         return FindScriptControl(module, path)->GetValue();
      })
      ///example: pulsewidth = me.get("oscillator~pulsewidth")
      ///raises KeyError if there's no control at that path
      .def("set", [](ScriptModule& module, std::string path, float value)
      {
         module.ScheduleUIControlValue(FindScriptControl(module, path), value, 0);
      })
      ///example: me.set("oscillator~pw", .2)
      .def("get_text", [](ScriptModule& module, std::string path) -> std::string
      {
         return GetControlText(FindScriptControl(module, path));
      })
      ///returns a text entry's text, or the label of a dropdown or radio button's current choice
      ///example: comment = me.get_text("comment~comment")
      ///example: waveform = me.get_text("oscillator~osc")
      .def("set_text", [](ScriptModule& module, std::string path, std::string text)
      {
         IUIControl* control = FindScriptControl(module, path);
         if (auto* textEntry = dynamic_cast<TextEntry*>(control))
            textEntry->SetText(text);
         else
            module.ScheduleUIControlValue(control, GetValueForLabel(control, text), 0);
      })
      ///sets a text entry's text, or picks a dropdown or radio button choice by its label
      ///example: me.set_text("comment~comment", "hello!")
      ///example: me.set_text("oscillator~osc", "saw")
      .def("get_control_info", [](ScriptModule& module, std::string path)
      {
         return GetControlInfo(FindScriptControl(module, path));
      })
      ///returns a dict describing a control: path, name, type, value, display_value, min, max, visible, plus "options" (list of {label, value}) for dropdowns and radio buttons and "text" for text entries
      ///example: me.get_control_info("oscillator~osc")["options"]
      .def("schedule_set", [](ScriptModule& module, float delay, std::string path, float value)
      {
         module.ScheduleUIControlValue(FindScriptControl(module, path), value, delay);
      })
      .def("get_path_prefix", [](ScriptModule& module)
      {
         std::string path = module.Path();
         if (ofIsStringInString(path, "~"))
         {
            return path.substr(0, path.rfind('~') + 1);
         }
         else 
         {
            return std::string("");
         }
      })
      ///returns prefix if script is run in prefab (example: prefab~), or return empty string if run on main screen
      ///example: active = me.get(me.get_path_prefix() + 'notesequencer~enabled')
      .def("adjust", [](ScriptModule& module, std::string path, float amount)
      {
         IUIControl* control = FindScriptControl(module, path);
         float min, max;
         control->GetRange(min, max);
         float value = ofClamp(control->GetValue() + amount, min, max);
         module.ScheduleUIControlValue(control, value, 0);
      })
      .def("highlight_line", [](ScriptModule& module, int lineNum, int scriptModuleIndex)
      {
         module.HighlightLine(lineNum, scriptModuleIndex);
      })
      .def("output", [](ScriptModule& module, py::object obj)
      {
         module.PrintText(py::str(obj));
      })
      ///example: me.output("hello world!")
      .def("me", [](ScriptModule& module)
      {
         return &module;
      })
      .def("stop", [](ScriptModule& module)
      {
         return module.Stop();
      })
      .def("get_caller", [](ScriptModule& module)
      ///example: me.get_caller().play_note(60,127)
      {
         return ScriptModule::sPriorExecutedModule;
      })
      .def("set_num_note_outputs", [](ScriptModule& module, int num)
      {
         module.SetNumNoteOutputs(num);
      })
      .def("connect_osc_input", [](ScriptModule& module, int port)
      {
         module.ConnectOscInput(port);
      })
      .def("send_cc", [](ScriptModule& module, int control, int value, int output_index)
      {
         module.SendCCFromScript(control, value, output_index);
      }, "control"_a, "value"_a, "output_index"_a = 0);
}

PYBIND11_EMBEDDED_MODULE(notesequencer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<NoteStepSequencer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<NoteStepSequencer, IDrawableModule>(m, "notesequencer")
      .def("set_step", [](NoteStepSequencer& seq, int step, int row, int velocity, float length)
      {
         seq.SetStep(step, row, velocity, length);
      }, "step"_a, "row"_a, "velocity"_a = 127, "length"_a = 1.0)
      .def("set_pitch", [](NoteStepSequencer& seq, int step, int pitch, int velocity, float length)
      {
         seq.SetPitch(step, pitch, velocity, length);
      }, "step"_a, "pitch"_a, "velocity"_a = 127, "length"_a = 1.0)
      .def("get_row", [](NoteStepSequencer& seq, int step)
      {
         return seq.GetRow(step);
      })
      .def("get_pitch", [](NoteStepSequencer& seq, int step)
      {
         return seq.GetPitch(step);
      })
      .def("get_velocity", [](NoteStepSequencer& seq, int step)
      {
         return seq.GetVelocity(step);
      })
      .def("get_length", [](NoteStepSequencer& seq, int step)
      {
         return seq.GetLength(step);
      })
      .def("get_step", [](NoteStepSequencer& seq, int step)
      {
          return py::make_tuple(
              seq.GetRow(step),
              seq.GetPitch(step),
              seq.GetVelocity(step),
              seq.GetLength(step)
          );
      });
      ///example: row, pitch, velocity, length = n.get_step(3)
}

PYBIND11_EMBEDDED_MODULE(drumsequencer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<StepSequencer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<StepSequencer, IDrawableModule>(m, "drumsequencer")
      .def("set", [](StepSequencer& seq, int step, int pitch, int velocity)
      {
         seq.SetStep(step, pitch, velocity);
      })
      .def("get", [](StepSequencer& seq, int step, int pitch)
      {
         return seq.GetStep(step, pitch);
      });
}

PYBIND11_EMBEDDED_MODULE(basslinesequencer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<BassLineSequencer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<BassLineSequencer, IDrawableModule> bassLineSequencerClass(m, "basslinesequencer");
   py::enum_<StepVelocityType>(bassLineSequencerClass, "StepVelocityType")
   .value("Off", StepVelocityType::Off)
   .value("Ghost", StepVelocityType::Ghost)
   .value("Normal", StepVelocityType::Normal)
   .value("Accent", StepVelocityType::Accent)
   .export_values();
   bassLineSequencerClass
   .def("set_step", [](BassLineSequencer& seq, int step, int tone, StepVelocityType velocity, bool tie)
        {
           seq.SetStep(step, tone, velocity, tie);
        });
}

namespace
{
   CircleSequencerRing* FindCircleSequencerRing(CircleSequencer& seq, int ring)
   {
      if (ring < 0 || ring >= seq.GetNumRings())
         throw py::index_error("no ring " + ofToString(ring) + " (there are " + ofToString(seq.GetNumRings()) + ", counted from 0)");
      return seq.GetRing(ring);
   }
}

PYBIND11_EMBEDDED_MODULE(circlesequencer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<CircleSequencer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   ///example: c = circlesequencer.get("circlesequencer")
   py::class_<CircleSequencer, IDrawableModule>(m, "circlesequencer")
      .def("get_num_rings", [](CircleSequencer& seq)
      {
         return seq.GetNumRings();
      })
      .def("get_steps", [](CircleSequencer& seq, int ring)
      {
         CircleSequencerRing* target = FindCircleSequencerRing(seq, ring);
         py::list steps;
         for (int i = 0; i < target->GetLength(); ++i)
            steps.append(target->GetStep(i));
         return steps;
      })
      ///the velocity (0..1, 0 = silent) of each step of a ring, clockwise from the top of the circle. ring 0 is the outer one
      .def("set_step", [](CircleSequencer& seq, int ring, int step, float velocity)
      {
         CircleSequencerRing* target = FindCircleSequencerRing(seq, ring);
         if (step < 0 || step >= target->GetLength())
            throw py::index_error("no step " + ofToString(step) + " (ring " + ofToString(ring) + " has " + ofToString(target->GetLength()) + ", counted from 0)");
         if (!(velocity >= 0 && velocity <= 1))
            throw py::value_error("velocity goes from 0 to 1 (0 silences the step)");
         target->SetStep(step, velocity);
      }, "ring"_a, "step"_a, "velocity"_a = .5f)
      ///example: c.set_step(0, 2, .8)
      .def("get_rotation", [](CircleSequencer& seq, int ring)
      {
         return FindCircleSequencerRing(seq, ring)->GetRotation();
      })
      ///how many steps a ring was rotated with its < and > buttons, positive is clockwise
      .def("set_rotation", [](CircleSequencer& seq, int ring, int steps)
      {
         FindCircleSequencerRing(seq, ring)->SetRotation(steps);
      });
      ///example: c.set_rotation(1, c.get_rotation(1) + 1)
}

PYBIND11_EMBEDDED_MODULE(grid, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<GridModule*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   ///example: g = grid.get("grid")  #assuming there's a grid called "grid" somewhere in the layout
   py::class_<GridModule, IDrawableModule>(m, "grid")
      .def("set", [](GridModule& grid, int col, int row, float value)
      {
         grid.Set(col, row, value);
      })
      .def("get", [](GridModule& grid, int col, int row)
      {
         return grid.Get(col, row);
      })
      .def("set_grid", [](GridModule& grid, int cols, int rows)
      {
         grid.SetGrid(cols, rows);
      })
      .def("set_label", [](GridModule& grid, int row, std::string label)
      {
         grid.SetLabel(row, label);
      })
      .def("set_color", [](GridModule& grid, int colorIndex, float r, float g, float b)
      {
         grid.SetColor(colorIndex, ofColor(r*255,g*255,b*255));
      })
      .def("highlight_cell", [](GridModule& grid, int col, int row, double delay, double duration, int colorIndex)
      {
         double startTime = ScriptModule::sMostRecentLineExecutedModule->GetScheduledTime(delay);
         double endTime = ScriptModule::sMostRecentLineExecutedModule->GetScheduledTime(delay + duration);
         grid.HighlightCell(col, row, startTime, endTime - startTime, colorIndex);
      }, "col"_a, "row"_a, "delay"_a, "duration"_a, "colorIndex"_a=1)
      .def("set_division", [](GridModule& grid, int division)
      {
         grid.SetDivision(division);
      })
      .def("set_momentary", [](GridModule& grid, bool momentary)
      {
         grid.SetMomentary(momentary);
      })
      .def("set_cell_color", [](GridModule& grid, int col, int row, int colorIndex)
      {
         grid.SetCellColor(col, row, colorIndex);
      })
      .def("get_cell_color", [](GridModule& grid, int col, int row)
      {
         return grid.GetCellColor(col, row);
      })
      .def("add_listener", [](GridModule& grid, ScriptModule* script)
      {
         grid.AddListener(script);
      })
      .def("clear", [](GridModule& grid)
      {
         grid.Clear();
      });
}

PYBIND11_EMBEDDED_MODULE(notecanvas, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<NoteCanvas*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<NoteCanvas, IDrawableModule>(m, "notecanvas")
      .def("add_note", [](NoteCanvas& canvas, double measurePos, int pitch, int velocity, double length)
      {
         canvas.AddNote(measurePos, pitch, velocity, length);
      })
      .def("clear", [](NoteCanvas& canvas)
      {
         canvas.Clear(NextBufferTime(false));
      })
      .def("fit", [](NoteCanvas& canvas)
      {
         canvas.FitNotes();
      });
}

PYBIND11_EMBEDDED_MODULE(dotsequencer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<DotSequencer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<DotSequencer, IDrawableModule>(m, "dotsequencer")
      .def("get_cols", [](DotSequencer& seq)
      {
         return seq.GetDotGrid()->GetCols();
      })
      .def("get_rows", [](DotSequencer& seq)
      {
         return seq.GetDotGrid()->GetRows();
      })
      .def("get_row_pitch", [](DotSequencer& seq, int row)
      {
         if (row < 0 || row >= seq.GetDotGrid()->GetRows())
            throw py::index_error("no row " + ofToString(row));
         return seq.GetRowPitch(row);
      })
      ///the pitch a row plays, from the module's notemode, octave and row offset
      .def("get_dots", [](DotSequencer& seq)
      {
         DotGrid* grid = seq.GetDotGrid();
         py::list ret;
         for (int row = 0; row < grid->GetRows(); ++row)
         {
            for (int col = 0; col < grid->GetCols(); ++col)
            {
               const DotGrid::DotData& data = grid->GetDataAt(col, row);
               if (data.mOn)
               {
                  py::dict dot;
                  dot["col"] = col;
                  dot["row"] = row;
                  dot["velocity"] = data.mVelocity;
                  dot["length"] = data.mLength;
                  ret.append(dot);
               }
            }
         }
         return ret;
      })
      ///[{col, row, velocity, length}] for every dot in the visible grid. velocity 0..1, length in steps after the dot's own (0 = one step)
      .def("set_dot", [](DotSequencer& seq, int col, int row, float velocity, float length)
      {
         DotGrid* grid = seq.GetDotGrid();
         if (col < 0 || col >= grid->GetCols() || row < 0 || row >= grid->GetRows())
            throw py::index_error("no cell at col " + ofToString(col) + ", row " + ofToString(row) + " (the grid has " + ofToString(grid->GetCols()) + " cols, " + ofToString(grid->GetRows()) + " rows)");
         if (velocity < 0 || velocity > 1)
            throw py::value_error("velocity goes from 0 to 1 (0 removes the dot)");
         if (length < 0)
            throw py::value_error("length can't be negative");
         grid->SetDot(col, row, velocity > 0, velocity, length);
      }, "col"_a, "row"_a, "velocity"_a = 1.0f, "length"_a = 0.0f)
      ///velocity 0..1, 0 removes the dot. length: how many steps the dot stretches past its own, like dragging it to the right (0 = one step)
      ///example: dotsequencer.get("dotsequencer").set_dot(0, 2, 1, 3)
      .def("clear", [](DotSequencer& seq)
      {
         seq.GetDotGrid()->Clear();
      });
}

namespace
{
   int FindEffectIndex(EffectChain& chain, const std::string& name)
   {
      const auto& effects = chain.GetEffects();
      for (int i = 0; i < (int)effects.size(); ++i)
      {
         if (effects[i]->Name() == name)
            return i;
      }
      std::string names;
      for (auto* effect : effects)
         names += (names.empty() ? "" : ", ") + std::string(effect->Name());
      throw py::key_error("no effect '" + name + "' in " + chain.Path() + (names.empty() ? " (it has no effects)" : " (its effects: " + names + ")"));
   }

   py::dict GetEffectInfo(EffectChain& chain, int index)
   {
      IAudioEffect* effect = chain.GetEffects()[index];
      py::dict info;
      info["index"] = index;
      info["name"] = std::string(effect->Name());
      info["type"] = effect->GetType();
      info["mix"] = chain.GetDryWet(index);
      return info;
   }
}

PYBIND11_EMBEDDED_MODULE(effectchain, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<EffectChain*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   m.def("get_effect_types", []()
   {
      return TheSynth->GetEffectFactory()->GetSpawnableEffects();
   });
   ///the effect types an effect chain can hold, as add_effect takes them
   py::class_<EffectChain, IDrawableModule>(m, "effectchain", py::multiple_inheritance())
      .def("get_effects", [](EffectChain& chain)
      {
         py::list ret;
         for (int i = 0; i < (int)chain.GetEffects().size(); ++i)
            ret.append(GetEffectInfo(chain, i));
         return ret;
      })
      ///[{index, name, type, mix}] in processing order. an effect's controls are at "<chain>~<name>~<control>", its dry/wet at "<chain>~mix<index>"
      .def("add_effect", [](EffectChain& chain, std::string type, std::string name)
      {
         auto types = TheSynth->GetEffectFactory()->GetSpawnableEffects();
         if (std::find(types.begin(), types.end(), type) == types.end())
            throw py::value_error("no effect type '" + type + "'; see effectchain.get_effect_types()");
         size_t count = chain.GetEffects().size();
         if (count >= MAX_EFFECTS_IN_CHAIN)
            throw py::value_error("an effect chain holds at most " + ofToString(MAX_EFFECTS_IN_CHAIN) + " effects");
         chain.AddEffect(type, name.empty() ? type : name, K(onTheFly));
         if (chain.GetEffects().size() != count + 1)
            throw std::runtime_error("couldn't add a " + type);
         return GetEffectInfo(chain, (int)count);
      }, "type"_a, "name"_a = "")
      ///adds an effect at the end of the chain, like the spawn button. name defaults to the type, made unique ("delay2"). returns the new effect as in get_effects()
      ///example: effectchain.get("effectchain").add_effect("delay")
      .def("remove_effect", [](EffectChain& chain, std::string name)
      {
         chain.DeleteEffect(FindEffectIndex(chain, name));
      })
      ///removes an effect by name; the ones after it move up, and their mix<n> controls follow them
      .def("move_effect", [](EffectChain& chain, std::string name, int index)
      {
         int from = FindEffectIndex(chain, name);
         int count = (int)chain.GetEffects().size();
         if (index < 0 || index >= count)
            throw py::index_error("index goes from 0 to " + ofToString(count - 1));
         while (from != index)
         {
            int direction = index > from ? 1 : -1;
            chain.MoveEffect(from, direction);
            from += direction;
         }
         return GetEffectInfo(chain, index);
      }, "name"_a, "index"_a);
      ///moves an effect to an index in the processing order (0 = first), keeping its mix. returns it as in get_effects()
}

PYBIND11_EMBEDDED_MODULE(sampleplayer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<SamplePlayer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<SamplePlayer, IDrawableModule>(m, "sampleplayer", py::multiple_inheritance())
      .def("set_cue_point", [](SamplePlayer& player, int pitch, float startSeconds, float lengthSeconds, float speed)
      {
         player.SetCuePoint(pitch, startSeconds, lengthSeconds, speed);
      })
      .def("fill", [](SamplePlayer& player, std::vector<float> data)
      {
         player.FillData(data);
      })
      .def("play_cue", [](SamplePlayer& player, int cue, float speedMult, float startOffsetSeconds)
      {
         ScriptModule* scriptModule = ScriptModule::sMostRecentLineExecutedModule;
         double time = scriptModule->GetScheduledTime(0);
         ModulationParameters modulation;
         modulation.pitchBend = scriptModule->GetPitchBend(cue);
         modulation.pitchBend->SetValue(log2(speedMult));
         modulation.modWheel = scriptModule->GetModWheel(cue);
         modulation.modWheel->SetValue(startOffsetSeconds);
         player.PlayNote(NoteMessage(time, cue, 127, -1, modulation));
      }, "cue"_a, "speedMult"_a = 1, "startOffsetSeconds"_a = 0)
      .def("get_length_seconds", [](SamplePlayer& player)
      {
         return player.GetLengthInSeconds();
      });
}

PYBIND11_EMBEDDED_MODULE(midicontroller, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<MidiController*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<MidiController, IDrawableModule> midiControllerClass(m, "midicontroller", py::multiple_inheritance());
   py::enum_<MidiMessageType>(midiControllerClass, "MidiMessageType")
      .value("Note", MidiMessageType::kMidiMessage_Note)
      .value("Control", MidiMessageType::kMidiMessage_Control)
      .value("Program", MidiMessageType::kMidiMessage_Program)
      .value("PitchBend", MidiMessageType::kMidiMessage_PitchBend)
      .export_values();
   py::enum_<ControlType>(midiControllerClass, "ControlType")
      .value("Slider", ControlType::kControlType_Slider)
      .value("SetValue", ControlType::kControlType_SetValue)
      .value("Toggle", ControlType::kControlType_Toggle)
      .value("Direct", ControlType::kControlType_Direct)
      .value("SetValueOnRelease", ControlType::kControlType_SetValueOnRelease)
      .value("Default", ControlType::kControlType_Default)
      .export_values();
   midiControllerClass
      .def("set_connection", [](MidiController& midicontroller, MidiMessageType messageType, int control, std::string controlPath, ControlType controlType, int value, int channel, int page, int midi_off, int midi_on, bool scale, bool blink, float increment, bool twoway, int feedbackControl, bool isPageless)
      {
         ScriptModule::sMostRecentLineExecutedModule->SetContext();
         IUIControl* uicontrol = TheSynth->FindUIControl(controlPath.c_str());
         if (uicontrol != nullptr)
         {
            auto* connection = midicontroller.AddControlConnection(messageType, control, channel, uicontrol, page);
            if (controlType != kControlType_Default)
               connection->mType = controlType;
            connection->mValue = value;
            connection->mMidiOffValue = midi_off;
            connection->mMidiOnValue = midi_on;
            connection->mScaleOutput = scale;
            connection->mBlink = blink;
            connection->mIncrementAmount = increment;
            connection->mTwoWay = twoway;
            connection->mFeedbackControl = feedbackControl;
            connection->mPageless = isPageless;
         }
         ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      }, "messageType"_a, "control"_a, "controlPath"_a, "controlType"_a = kControlType_Default, "value"_a = 0, "channel"_a = -1, "page"_a=0, "midi_off"_a=0, "midi_on"_a = 127, "scale"_a = false, "blink"_a = false, "increment"_a = 0, "twoway"_a = true, "feedbackControl"_a = -1, "isPageless"_a = false)
      ///example: m.set_connection(m.Control, 32, "oscillator~pw"), or m.set_connection(m.Note, 10, "oscillator~osc", m.SetValue, 2)
      .def("send_note", [](MidiController& midicontroller, int pitch, int velocity, bool forceNoteOn, int channel, int page)
      {
         midicontroller.SendNote(page, pitch, velocity, forceNoteOn, channel);
      }, "pitch"_a, "velocity"_a, "forceNoteOn"_a = false, "channel"_a = -1, "page"_a = 0)
      .def("send_cc", [](MidiController& midicontroller, int ctl, int value, int channel, int page)
      {
         midicontroller.SendCC(page, ctl, value, channel);
      }, "ctl"_a, "value"_a, "channel"_a = -1, "page"_a = 0)
      .def("send_program_change", [](MidiController& midicontroller, int program, int channel, int page)
      {
         midicontroller.SendProgramChange(page, program, channel);
      }, "program"_a, "channel"_a = -1, "page"_a = 0)
      .def("send_pitchbend", [](MidiController& midicontroller, int bend, int channel, int page)
      {
         midicontroller.SendPitchBend(page, bend, channel);
      }, "bend"_a, "channel"_a = -1, "page"_a = 0)
      .def("send_data", [](MidiController& midicontroller, int a, int b, int c, int page)
      {
         midicontroller.SendData(page, a, b, c);
      }, "a"_a, "b"_a, "c"_a, "page"_a = 0)
      .def("send_sysex", [](MidiController& midicontroller, std::string data, int page)
      {
         midicontroller.SendSysEx(page, data);
      }, "data"_a, "page"_a = 0)
      ///description: Sends a system exclusive message. The given data will be wrapped with header and tail bytes of 0xf0 and 0xf7. The example enables Programmer-Mode on a Launchpad X. 
      ///example: m.send_sysex(bytes([0, 32, 41, 2, 12, 14, 1]) 
      .def("add_script_listener", [](MidiController& midicontroller, ScriptModule* script)
      {
         midicontroller.AddScriptListener(script);
      })
      .def("resync_controller_state", [](MidiController& midicontroller)
      {
         midicontroller.ResyncControllerState();
      });
}

PYBIND11_EMBEDDED_MODULE(linnstrument, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<LinnstrumentControl*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<LinnstrumentControl, IDrawableModule> linnClass(m, "linnstrumentcontrol");

   linnClass.def("set_color", [](LinnstrumentControl& linnstrument, int x, int y, LinnstrumentControl::LinnstrumentColor color)
      {
         linnstrument.SetGridColor(x, y, color);
      });
   py::enum_<LinnstrumentControl::LinnstrumentColor>(linnClass, "LinnstrumentColor")
      .value("Off", LinnstrumentControl::LinnstrumentColor::kLinnColor_Off)
      .value("Red", LinnstrumentControl::LinnstrumentColor::kLinnColor_Red)
      .value("Yellow", LinnstrumentControl::LinnstrumentColor::kLinnColor_Yellow)
      .value("Green", LinnstrumentControl::LinnstrumentColor::kLinnColor_Green)
      .value("Cyan", LinnstrumentControl::LinnstrumentColor::kLinnColor_Cyan)
      .value("Blue", LinnstrumentControl::LinnstrumentColor::kLinnColor_Blue)
      .value("Magenta", LinnstrumentControl::LinnstrumentColor::kLinnColor_Magenta)
      .value("Black", LinnstrumentControl::LinnstrumentColor::kLinnColor_Black)
      .value("White", LinnstrumentControl::LinnstrumentColor::kLinnColor_White)
      .value("Orange", LinnstrumentControl::LinnstrumentColor::kLinnColor_Orange)
      .value("Lime", LinnstrumentControl::LinnstrumentColor::kLinnColor_Lime)
      .value("Pink", LinnstrumentControl::LinnstrumentColor::kLinnColor_Pink)
      .export_values();
}

PYBIND11_EMBEDDED_MODULE(osccontroller, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      MidiController* midicontroller = dynamic_cast<MidiController*>(TheSynth->FindModule(path));
      if (midicontroller)
      {
         auto* ret = dynamic_cast<OscController*>(midicontroller->GetNonstandardController());
         if (ret != nullptr)
            ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(midicontroller);
         ScriptModule::sMostRecentLineExecutedModule->ClearContext();
         return ret;
      }
      else
      {
         ScriptModule::sMostRecentLineExecutedModule->ClearContext();
         return (OscController*)nullptr;
      }
   }, py::return_value_policy::reference);
   py::class_<OscController>(m, "osccontroller")
      .def("add_control", [](OscController& osccontroller, std::string address, bool isFloat)
      {
         osccontroller.AddControl(address, isFloat);
      });
}

PYBIND11_EMBEDDED_MODULE(oscoutput, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<OSCOutput*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<OSCOutput, IDrawableModule>(m, "oscoutput")
      .def("send_float", [](OSCOutput& oscoutput, std::string address, float val)
      {
         oscoutput.SendFloat(address, val);
      })
      .def("send_int", [](OSCOutput& oscoutput, std::string address, int val)
      {
         oscoutput.SendInt(address, val);
      })
      .def("send_string", [](OSCOutput& oscoutput, std::string address, std::string val)
      {
         oscoutput.SendString(address, val);
      });
}

namespace
{
   void StartEnvelope(EnvelopeModulator& envelope, double time, const std::vector< std::tuple<float,float> >& stages)
   {
      ::ADSR adsr;
      adsr.SetNumStages((int)stages.size());
      adsr.GetHasSustainStage() = false;
      for (int i=0; i<adsr.GetNumStages() && i<(int)stages.size(); ++i)
      {
         adsr.GetStageData(i).time = std::get<0>(stages[i]);
         adsr.GetStageData(i).target = std::get<1>(stages[i]);
      }
      envelope.Start(time, adsr);
   }
}

PYBIND11_EMBEDDED_MODULE(envelope, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<EnvelopeModulator*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<EnvelopeModulator, IDrawableModule>(m, "envelope")
      .def("start", [](EnvelopeModulator& envelope, std::vector< std::tuple<float,float> > stages)
      {
         double time = ScriptModule::sMostRecentLineExecutedModule->GetScheduledTime(0);
         StartEnvelope(envelope, time, stages);
      })
      .def("schedule", [](EnvelopeModulator& envelope, float delay, std::vector< std::tuple<float,float> > stages)
      {
         double time = ScriptModule::sMostRecentLineExecutedModule->GetScheduledTime(delay);
         StartEnvelope(envelope, time, stages);
      });
}

PYBIND11_EMBEDDED_MODULE(drumplayer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<DrumPlayer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<DrumPlayer, IDrawableModule>(m, "drumplayer", py::multiple_inheritance())
      .def("import_sampleplayer_cue", [](DrumPlayer& drumPlayer, SamplePlayer* samplePlayer, int srcCueIndex, int destHitIndex)
      {
         drumPlayer.ImportSampleCuePoint(samplePlayer, srcCueIndex, destHitIndex);
      });
}

PYBIND11_EMBEDDED_MODULE(vstplugin, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<VSTPlugin*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<VSTPlugin, IDrawableModule> vstpluginClass(m, "vstplugin", py::multiple_inheritance());
      vstpluginClass
         .def("send_cc", [](VSTPlugin& vstplugin, int ctl, int value, int channel)
      {
         vstplugin.SendMidi(juce::MidiMessage::controllerEvent(std::clamp(channel, 1, 16), ctl, value));
      })
         .def("send_program_change", [](VSTPlugin& vstplugin, int program, int channel)
      {
         vstplugin.SendMidi(juce::MidiMessage::programChange(std::clamp(channel, 1, 16), program));
      })
         .def("send_data", [](VSTPlugin& vstplugin, int a, int b, int c)
      {
         vstplugin.SendMidi(juce::MidiMessage(a, b, c));
      })
         .def("get_plugin_status", [](VSTPlugin& vstplugin)
      {
         py::dict status("name"_a = vstplugin.GetPluginName(),
                         "format"_a = vstplugin.GetPluginFormatName(),
                         "id"_a = vstplugin.GetPluginId(),
                         "loading"_a = vstplugin.IsPluginLoading(),
                         "ready"_a = vstplugin.IsPluginReady(),
                         "error"_a = vstplugin.GetLoadError());
         if (auto* instance = dynamic_cast<juce::AudioPluginInstance*>(vstplugin.GetAudioProcessor()))
            status["identifier"] = instance->getPluginDescription().createIdentifierString().toStdString();
         return status;
      })
      ///plugins load asynchronously: poll until "loading" is false, then check "ready" and "error"
      .def("get_parameters", [](VSTPlugin& vstplugin)
      {
         py::list ret;
         auto* processor = vstplugin.GetAudioProcessor();
         if (processor == nullptr || !vstplugin.IsPluginReady())
            return ret;
         const auto& parameters = processor->getParameters();
         for (int i = 0; i < parameters.size(); ++i)
            ret.append(GetParameterInfo(i, parameters[i]));
         return ret;
      })
      ///all of the plugin's parameters, not only those with a slider: [{index, name, value, display, id?, unit?, boolean?, steps?, options?}]. value is normalized 0..1
      .def("get_parameter", [](VSTPlugin& vstplugin, int index)
      {
         return GetParameterInfo(index, GetParameter(vstplugin, index));
      })
      .def("get_value_texts", [](VSTPlugin& vstplugin, int index, std::vector<float> values)
      {
         auto* parameter = GetParameter(vstplugin, index);
         std::vector<std::string> ret;
         ret.reserve(values.size());
         for (float value : values)
            ret.push_back(parameter->getText(juce::jlimit(0.0f, 1.0f, value), 64).toStdString());
         return ret;
      })
      ///the text the plugin shows for each of the values (normalized 0..1), without changing the parameter. finds the choices of a parameter the plugin reports as continuous
      .def("set_parameter", [](VSTPlugin& vstplugin, int index, float value)
      {
         auto* parameter = GetParameter(vstplugin, index);
         parameter->setValueNotifyingHost(juce::jlimit(0.0f, 1.0f, value));
         return GetParameterInfo(index, parameter);
      });
      ///value is normalized 0..1 (clamped); returns the parameter as the plugin now reports it, see "display"
}

PYBIND11_EMBEDDED_MODULE(snapshots, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<Snapshots*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<Snapshots, IDrawableModule>(m, "snapshots")
      .def("get_size", [](Snapshots& snapshots)
      {
         return snapshots.GetSize();
      })
      .def("get_current_snapshot", [](Snapshots& snapshots)
      {
         return snapshots.GetCurrentSnapshot();
      })
      .def("has_snapshot", [](Snapshots& snapshots, int index)
      {
         return snapshots.HasSnapshot(index);
      })
      .def("set_snapshot", [](Snapshots& snapshots, int index)
      {
         snapshots.SetSnapshot(index, gTime);
      })
      .def("store_snapshot", [](Snapshots& snapshots, int index, std::string label)
      {
         if (index >= 0 && index < snapshots.GetSize())
         {
            if (!label.empty())
               snapshots.SetLabel(index, label);
            snapshots.StoreSnapshot(index, true);
         }
      }, "index"_a, "label"_a = "")
      .def("delete_snapshot", [](Snapshots& snapshots, int index)
      {
         snapshots.DeleteSnapshot(index);
      })
      .def("get_label", [](Snapshots& snapshots, int index)
      {
         if (index < 0 || index >= snapshots.GetSize())
            throw py::index_error("no snapshot " + ofToString(index));
         return snapshots.GetLabel(index);
      })
      .def("set_label", [](Snapshots& snapshots, int index, std::string label)
      {
         if (index < 0 || index >= snapshots.GetSize())
            throw py::index_error("no snapshot " + ofToString(index));
         if (label.empty())
            throw py::value_error("a snapshot name can't be empty");
         snapshots.SetLabel(index, label);
      });
      ///renames a snapshot, like cmd-clicking it. recalling snapshots (also by pulse or index) is unaffected
}

PYBIND11_EMBEDDED_MODULE(interface, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<ControlInterface*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<ControlInterface, IDrawableModule>(m, "interface")
      .def("add_float_slider", [](ControlInterface& interface, std::string name, float defaultValue, float min, float max)
      {
         interface.AddFloatSlider(name, defaultValue, min, max);
      })
      .def("add_int_slider", [](ControlInterface& interface, std::string name, int defaultValue, int min, int max)
      {
         interface.AddIntSlider(name, defaultValue, min, max);
      })
      .def("clear_controls", [](ControlInterface& interface)
      {
         interface.ClearAllControls();
      });
}

PYBIND11_EMBEDDED_MODULE(beats, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<Beats*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<Beats, IDrawableModule>(m, "beats", py::multiple_inheritance())
      .def("add_sample", [](Beats& beats, std::string sample)
      {
         std::vector<std::string> files;
         files.push_back(sample);
         beats.FilesDropped(files, 0, 0);
      })
      .def("clear", [](Beats& beats)
      {
         beats.ClearSamples();
      });
}

PYBIND11_EMBEDDED_MODULE(abletongriddevice, m)
{
   m.def("get_current", []()
   {
      return ScriptModule::sCurrentAbletonGridDevice;
   }, py::return_value_policy::reference);
   py::class_<IAbletonGridDevice>(m, "abletongriddevice")
      .def("set_led", [](IAbletonGridDevice& grid, int index, int color, int flashColor = -1)
      {
         grid.SetLed(index, color, flashColor);
      }, "index"_a, "color"_a, "flashColor"_a = -1)
      .def("get_button_state", [](IAbletonGridDevice& grid, int buttonIndex)
      {
         return grid.GetButtonState(buttonIndex);
      })
      .def("display_screen_message", [](IAbletonGridDevice& grid, std::string message, float durationMs = 500)
      {
         grid.DisplayScreenMessage(message, durationMs);
      }, "message"_a, "durationMs"_a = 500);
}

PYBIND11_EMBEDDED_MODULE(sessionorganizer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<SessionOrganizer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<SessionOrganizer>(m, "sessionorganizer")
      .def("get_track", [](SessionOrganizer& sessionOrganizer, int trackIndex)
      {
         return sessionOrganizer.GetTrack(trackIndex);
      }, py::return_value_policy::reference);
}

PYBIND11_EMBEDDED_MODULE(trackorganizer, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = dynamic_cast<TrackOrganizer*>(TheSynth->FindModule(path));
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   py::class_<TrackOrganizer>(m, "trackorganizer")
      .def("get_color", [](TrackOrganizer& trackOrganizer)
      {
         std::vector<float> color;
         ofColor trackColor = trackOrganizer.GetColor();
         color.push_back(trackColor.r / 255.0f);
         color.push_back(trackColor.g / 255.0f);
         color.push_back(trackColor.b / 255.0f);
         return color;
      })
      .def("get_level", [](TrackOrganizer& trackOrganizer)
      {
         if (trackOrganizer.GetGain())
         {
            float level, watermarkLevel;
            trackOrganizer.GetGain()->GetLevel(level, watermarkLevel);
            return level;
         }
         return 0.0f;
      })
      .def("get_enabled_control", [](TrackOrganizer& trackOrganizer)
      {
         if (trackOrganizer.GetEnabledControl())
            return trackOrganizer.GetEnabledControl()->Path();
         return std::string();
      });
}

PYBIND11_EMBEDDED_MODULE(module, m)
{
   m.def("get", [](std::string path)
   {
      ScriptModule::sMostRecentLineExecutedModule->SetContext();
      auto* ret = TheSynth->FindModule(path);
      ScriptModule::sMostRecentLineExecutedModule->OnModuleReferenceBound(ret);
      ScriptModule::sMostRecentLineExecutedModule->ClearContext();
      return ret;
   }, py::return_value_policy::reference);
   m.def("create", [](std::string moduleType, float x, float y)
   {
      ModuleFactory::Spawnable spawnable;
      spawnable.mLabel = moduleType;
      return TheSynth->SpawnModuleOnTheFly(spawnable, x, y);
   }, py::return_value_policy::reference);
   m.def("create_plugin", [](std::string plugin, float x, float y)
   {
      ModuleFactory::Spawnable spawnable;
      spawnable.mSpawnMethod = ModuleFactory::SpawnMethod::Plugin;
      spawnable.mPluginDesc = FindPlugin(plugin);
      spawnable.mLabel = spawnable.mPluginDesc.name.toStdString();
      return TheSynth->SpawnModuleOnTheFly(spawnable, x, y);
   }, py::return_value_policy::reference);
   ///plugin: identifier or name (exact, then partial) from bespoke.get_plugins(). the plugin loads asynchronously, see vstplugin get_plugin_status()
   ///example: module.create_plugin("Surge XT", 100, 200)
   m.def("create_prefab", [](std::string file, float x, float y)
   {
      if (file.find('/') != std::string::npos || file.find('\\') != std::string::npos)
         throw py::value_error("give a file name from bespoke.get_prefabs(), not a path");
      if (!juce::String(file).endsWithIgnoreCase(".pfb"))
         file += ".pfb";
      if (!juce::File(ofToDataPath("prefabs" + GetPathSeparator() + file)).existsAsFile())
         throw py::value_error("no prefab named '" + file + "', see bespoke.get_prefabs()");
      ModuleFactory::Spawnable spawnable;
      spawnable.mSpawnMethod = ModuleFactory::SpawnMethod::Prefab;
      spawnable.mLabel = file;
      return TheSynth->SpawnModuleOnTheFly(spawnable, x, y);
   }, py::return_value_policy::reference);
   ///file: name from bespoke.get_prefabs(), with or without .pfb. returns the prefab module; its modules are inside it, e.g. "prefab~drumsequencer"
   ///example: module.create_prefab("drumsequencerGM.pfb", 100, 200)
   py::class_<IDrawableModule>(m, "module")
      .def("get_category", [](IDrawableModule& module)
      {
         return GetCategoryName(module.GetModuleCategory());
      })
      .def("get_transport_priority", [](IDrawableModule& module) -> py::object
      {
         auto* timeListener = dynamic_cast<ITimeListener*>(&module);
         if (timeListener == nullptr)
            return py::none();
         return py::int_(timeListener->mTransportPriority);
      })
      ///order of the modules that act on the same transport step: lower runs first (default 100). None if the module doesn't run on the transport
      .def("set_transport_priority", [](IDrawableModule& module, int priority)
      {
         auto* timeListener = dynamic_cast<ITimeListener*>(&module);
         if (timeListener == nullptr)
            throw py::value_error("'" + module.Path() + "' doesn't run on the transport, so it has no transport priority");
         if (priority < -9999 || priority > 9999)
            throw py::value_error("a transport priority goes from -9999 to 9999");
         module.GetSaveData().SetInt("transport_priority", priority, -9999, 9999, K(isTextField));
         timeListener->mTransportPriority = priority;
      })
      ///like transport_priority in the module's triangle menu, and saved with the patch the same way
      ///example: give a sequencer that switches snapshots priority 0, so it runs before the sequencers it changes
      .def("get_grids", [](IDrawableModule& module)
      {
         py::list ret;
         for (auto* grid : module.GetUIGrids())
         {
            if (grid != nullptr)
               ret.append(py::dict("path"_a = grid->Path(), "cols"_a = grid->GetCols(), "rows"_a = grid->GetRows(), "showing"_a = grid->IsShowing()));
         }
         return ret;
      })
      ///[{path, cols, rows, showing}] for the module's grids and its children's
      .def("get_grid", [](IDrawableModule& module, std::string path)
      {
         return GetGridCells(FindGrid(module, path));
      })
      ///{cols, rows, cells}: cells[row][col], from 0 to 1. same grids as get_control_info's type "grid"
      ///row 0 is drawn at the top, except in flipped grids: a note sequencer's notegrid has row 0 as its lowest pitch, drawn at the bottom, and the cell is the note length
      .def("set_grid_cell", [](IDrawableModule& module, std::string path, int col, int row, float value)
      {
         UIGrid* grid = FindGrid(module, path);
         if (col < 0 || col >= grid->GetCols() || row < 0 || row >= grid->GetRows())
            throw py::value_error("cell (" + ofToString(col) + ", " + ofToString(row) + ") is outside '" + path + "', which has " + ofToString(grid->GetCols()) + " columns and " + ofToString(grid->GetRows()) + " rows");
         CheckGridValue(value);
         grid->SetVal(col, row, value);
         return grid->GetVal(col, row);
      })
      ///like clicking the cell: the module updates from it. returns the cell's value afterwards, which the module may have changed (a control sequencer snaps it to its steps)
      .def("set_grid", [](IDrawableModule& module, std::string path, std::vector<std::vector<float>> cells)
      {
         UIGrid* grid = FindGrid(module, path);
         if ((int)cells.size() != grid->GetRows())
            throw py::value_error("'" + path + "' has " + ofToString(grid->GetRows()) + " rows, got " + ofToString(cells.size()));
         for (int row = 0; row < (int)cells.size(); ++row)
         {
            if ((int)cells[row].size() != grid->GetCols())
               throw py::value_error("row " + ofToString(row) + " of '" + path + "' needs " + ofToString(grid->GetCols()) + " values, got " + ofToString(cells[row].size()));
            for (float value : cells[row])
               CheckGridValue(value);
         }
         //clear first: in a grid with one cell per column, setting a cell clears the rest of its column
         for (int pass = 0; pass < 2; ++pass)
         {
            for (int row = 0; row < (int)cells.size(); ++row)
            {
               for (int col = 0; col < (int)cells[row].size(); ++col)
               {
                  if ((cells[row][col] == 0) == (pass == 0))
                     grid->SetVal(col, row, cells[row][col]);
               }
            }
         }
         return GetGridCells(grid);
      })
      ///writes the whole grid, cells[row][col] as get_grid gives them; only changed cells notify the module. returns the grid afterwards
      .def("enter_text", [](IDrawableModule& module, std::string path, std::string text)
      {
         ScriptModule::sMostRecentLineExecutedModule->SetContext();
         auto* entry = dynamic_cast<TextEntry*>(module.FindUIControl(path.c_str(), false));
         ScriptModule::sMostRecentLineExecutedModule->ClearContext();
         if (entry == nullptr)
            throw py::value_error("'" + path + "' is not a text field of '" + module.Path() + "'");
         if (entry->GetTextEntryType() != kTextEntry_Text)
            throw py::value_error("'" + path + "' is a number field, set it with set()");
         entry->SetTextAndNotify(text);
         return std::string(entry->GetText());
      })
      ///like typing the text and pressing enter, so the module reacts (set_text only stores it). returns the text now shown
      .def("get_outputs", [](IDrawableModule& module)
      {
         py::list ret;
         const auto sources = module.GetPatchCableSources();
         for (int i = 0; i < (int)sources.size(); ++i)
         {
            PatchCableSource* source = sources[i];
            if (source == nullptr)
               continue;
            py::list targets;
            for (auto* cable : source->GetPatchCables())
            {
               if (cable != nullptr && cable->GetTarget() != nullptr)
                  targets.append(cable->GetTarget()->Path());
            }
            ret.append(py::dict("index"_a = i,
                                "type"_a = GetConnectionTypeName(source->GetConnectionType()),
                                "enabled"_a = source->Enabled(),
                                "targets"_a = targets));
         }
         return ret;
      })
      ///[{index, type, enabled, targets}] per output. type: note, audio, pulse, modulator, valuesetter, uicontrol, grid or special
      .def("add_target", [](IDrawableModule& module, std::string targetPath, int output)
      {
         PatchCableSource* source = GetOutput(module, output);
         IClickable* target = FindCableTarget(targetPath);
         for (auto* cable : source->GetPatchCables())
         {
            if (cable != nullptr && cable->GetTarget() == target)
               return false;
         }
         source->FindValidTargets();
         if (!source->IsValidTarget(target))
            throw py::value_error("'" + targetPath + "' can't be connected to that " + GetConnectionTypeName(source->GetConnectionType()) + " output");
         if (source->GetConnectionType() == kConnectionType_Audio && source->GetTarget() != nullptr)
            throw py::value_error("an audio output only feeds one module");
         return source->AddPatchCable(target) != nullptr;
      }, "target"_a, "output"_a = 0)
      ///adds a cable, keeping the existing ones. false if it was already connected. note, pulse and modulator outputs can feed several targets, audio outputs only one
      .def("remove_target", [](IDrawableModule& module, std::string targetPath, int output)
      {
         PatchCableSource* source = GetOutput(module, output);
         IClickable* target = FindCableTarget(targetPath);
         for (auto* cable : source->GetPatchCables())
         {
            if (cable != nullptr && cable->GetTarget() == target)
            {
               source->RemovePatchCable(cable);
               //removing any cable forgets the audio receiver; give it back to the cable that's left
               const auto& left = source->GetPatchCables();
               if (!left.empty() && left[0] != nullptr && left[0]->GetTarget() != nullptr && source->GetConnectionType() == kConnectionType_Audio)
                  source->SetPatchCableTarget(left[0], left[0]->GetTarget(), false);
               return true;
            }
         }
         return false;
      }, "target"_a, "output"_a = 0)
      ///removes the cable to that target. false if there was none
      .def("clear_targets", [](IDrawableModule& module, int output)
      {
         GetOutput(module, output)->ClearPatchCables();
      }, "output"_a = 0)
      ///removes every cable of that output
      .def("set_position", [](IDrawableModule& module, float x, float y)
      {
         module.SetPosition(x,y);
      })
      .def("get_position_x", [](IDrawableModule& module)
      {
         return module.GetPosition().x;
      })
      .def("get_position_y", [](IDrawableModule& module)
      {
         return module.GetPosition().y;
      })
      .def("get_width", [](IDrawableModule& module)
      {
         float w, h;
         module.GetDimensions(w, h);
         return w;
      })
      .def("get_height", [](IDrawableModule& module)
      {
         float w, h;
         module.GetDimensions(w, h);
         return h;
      })
      .def("set_target", [](IDrawableModule& module, IDrawableModule* target)
      {
         module.SetTarget(target);
      })
      .def("set_target", [](IDrawableModule& module, std::string targetPath)
      {
         IClickable* target = TheSynth->FindModule(targetPath);
         if (target == nullptr)
            target = TheSynth->FindUIControl(targetPath);
         module.SetTarget(target);
      })
      .def("set_target", [](IDrawableModule& module, int cableSourceIndex, std::string targetPath)
      {
         IClickable* target = TheSynth->FindModule(targetPath);
         if (target == nullptr)
            target = TheSynth->FindUIControl(targetPath);
         const auto cableSource = module.GetPatchCableSource(cableSourceIndex);
         if (cableSource)
            cableSource->SetTarget(target);
      })
      .def("get_target", [](IDrawableModule& module)
      {
         auto* cable = module.GetPatchCableSource();
         if (cable && cable->GetTarget())
            return cable->GetTarget()->Path();
         return std::string();
      })
      .def("get_targets", [](IDrawableModule& module)
      {
         std::vector<std::string> ret;
         for (auto* source : module.GetPatchCableSources())
         {
            if (source == nullptr)
               continue;

            for (auto* cable : source->GetPatchCables())
            {
               if (cable != nullptr && cable->GetTarget() != nullptr)
                  ret.push_back(cable->GetTarget()->Path());
            }
         }
         return ret;
      })
      .def("set_name", [](IDrawableModule& module, std::string name)
      {
         module.SetName(name.c_str());
      })
      .def("get_name", [](IDrawableModule& module)
      {
         return module.Name();
      })
      .def("delete", [](IDrawableModule& module)
      {
         module.GetOwningContainer()->DeleteModule(&module, !K(fail));
      })
      .def("set", [](IDrawableModule& module, std::string path, float value)
      {
         FindModuleControl(module, path)->SetValue(value, ScriptModule::sMostRecentRunTime);
      })
      ///paths can reach into child modules, like "freeverb~room size" on an effectchain. raises KeyError if there's no such control
      .def("get", [](IDrawableModule& module, std::string path)
      {
         return FindModuleControl(module, path)->GetValue();
      })
      .def("adjust", [](IDrawableModule& module, std::string path, float amount)
      {
         IUIControl* control = FindModuleControl(module, path);
         float min, max;
         control->GetRange(min, max);
         float value = ofClamp(control->GetValue() + amount, min, max);
         control->SetValue(value, ScriptModule::sMostRecentRunTime);
      })
      .def("get_text", [](IDrawableModule& module, std::string path)
      {
         return GetControlText(FindModuleControl(module, path));
      })
      ///returns a text entry's text, or the label of a dropdown or radio button's current choice
      ///example: m = module.get("oscillator"); waveform = m.get_text("osc")
      .def("set_text", [](IDrawableModule& module, std::string path, std::string text)
      {
         IUIControl* control = FindModuleControl(module, path);
         if (auto* textEntry = dynamic_cast<TextEntry*>(control))
            textEntry->SetText(text);
         else
            control->SetValue(GetValueForLabel(control, text), ScriptModule::sMostRecentRunTime);
      })
      ///sets a text entry's text, or picks a dropdown or radio button choice by its label. raises ValueError listing the options if the label isn't one
      ///example: m = module.get("oscillator"); m.set_text("osc", "saw")
      .def("get_type", [](IDrawableModule& module)
      {
         return module.GetTypeName();
      })
      ///returns the module's type, as it appears in the spawn menu
      ///example: module.get("filter").get_type()   # "biquad"
      .def("get_path", [](IDrawableModule& module)
      {
         return module.Path();
      })
      .def("get_controls", [](IDrawableModule& module, bool include_hidden)
      {
         return GetControlPaths(&module, include_hidden, K(relative));
      }, "include_hidden"_a = false)
      ///returns the names of this module's controls, relative to the module, so they can be passed to get() and set(). child modules' controls are included, like "freeverb~room size". hidden controls are left out unless include_hidden is True
      .def("get_control_info", [](IDrawableModule& module, std::string path)
      {
         return GetControlInfo(FindModuleControl(module, path));
      })
      ///returns a dict describing a control: path, name, type, value, display_value, min, max, visible, plus "options" (list of {label, value}) for dropdowns and radio buttons and "text" for text entries
      ///example: module.get("oscillator").get_control_info("osc")["options"]
      .def("get_level", [](IDrawableModule& module, float seconds)
      {
         auto* source = dynamic_cast<IAudioSource*>(&module);
         if (source == nullptr)
            throw py::type_error(module.Path() + " doesn't output audio");
         RollingBuffer* buffer = source->GetVizBuffer();
         int numSamples = ofClamp((int)(seconds * gSampleRate), 1, buffer->Size());
         py::list channelPeaks;
         py::list channelRms;
         float peak = 0;
         float rms = 0;
         for (int ch = 0; ch < buffer->NumChannels(); ++ch)
         {
            float channelPeak = 0;
            double sumOfSquares = 0;
            for (int i = 0; i < numSamples; ++i)
            {
               float sample = buffer->GetSample(i, ch);
               channelPeak = MAX(channelPeak, fabsf(sample));
               sumOfSquares += sample * sample;
            }
            float channelRmsValue = sqrtf(sumOfSquares / numSamples);
            channelPeaks.append(channelPeak);
            channelRms.append(channelRmsValue);
            peak = MAX(peak, channelPeak);
            rms = MAX(rms, channelRmsValue);
         }
         py::dict level;
         level["peak"] = peak;
         level["rms"] = rms;
         level["channel_peak"] = channelPeaks;
         level["channel_rms"] = channelRms;
         return level;
      }, "seconds"_a = 0.05)
      ///measures the module's audio output over the last "seconds" (at most 0.1). returns a dict: "peak" and "rms" (linear, loudest channel) plus per-channel lists "channel_peak" and "channel_rms"
      ///example: module.get("output").get_level()["peak"]
      .def("set_focus", [](IDrawableModule& module, float zoom)
      {
         ofRectangle module_rect = module.GetRect();
         if (zoom >= 0.1)
            gDrawScale = ofClamp(zoom, 0.1, 8);
         else if (fabs(zoom) < 0.1) // Close to 0
         {
            //calculate zoom to view the entire module
            float margin = 60;
            float w_ratio = ofGetWidth() / (module_rect.width + margin);
            float h_ratio = ofGetHeight() / (module_rect.height + margin);
            float ratio = (w_ratio < h_ratio) ? w_ratio : h_ratio;
            gDrawScale = ofClamp(ratio, 0.1, 8);
         }
         // Move viewport to centered on the module
         float w, h;
         TheTitleBar->GetDimensions(w, h);
         TheSynth->SetDrawOffset(ofVec2f(-module_rect.x + ofGetWidth() / gDrawScale / 2 - module_rect.width / 2, -module_rect.y + ofGetHeight() / gDrawScale / 2 - (module_rect.height - h / 2) / 2));
      });
      ///description: zoom = 0: zoom module to full screen, zoom = 0.1 - 8: zoom to specified zoomlevel
      ///example: ns = me.get("notesequencer"); ns.set_focus(2)
}

